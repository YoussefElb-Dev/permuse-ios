package app.permuse.android;

import android.annotation.SuppressLint;
import android.Manifest;
import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Rect;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.webkit.*;
import android.window.OnBackInvokedCallback;
import android.window.OnBackInvokedDispatcher;
import android.widget.FrameLayout;
import java.io.*;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.*;
import org.json.*;

public final class MainActivity extends Activity {
    private static final String ORIGIN = "https://workspace.permuse.invalid";
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private FrameLayout frame;
    private WebView web;
    private ProviderStore store;
    private LocalWeather weather;
    private Future<?> job;
    private int active = -1;
    private boolean foreground;
    private static final int PICK_PHOTO = 82;
    private static final int EXPORT_PRINT = 83;
    private String exportingPrint;
    private ChatPhoto photo;
    private String pickerThread, pickerBase, pickerModel;
    private int insetTopPx, insetRightPx, insetBottomPx, insetLeftPx, imeBottomPx;
    private boolean imeVisible;
    private boolean hasInsets;
    private boolean pageReady;
    private boolean imeAnimating;
    private final Rect visibleFrame = new Rect();
    private final int[] frameLocation = new int[2];
    private ViewTreeObserver.OnGlobalLayoutListener legacyLayoutListener;
    private OnBackInvokedCallback backCallback;

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        store = new ProviderStore(this);
        weather = new LocalWeather(this);
        frame = new FrameLayout(this);
        web = new WebView(this);
        int graphite = Color.rgb(21,21,21);
        frame.setBackgroundColor(graphite); web.setBackgroundColor(graphite);
        configureEdgeToEdge();
        frame.addView(web, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        setContentView(frame);
        applyDarkBarIconAppearance();
        installInsetListeners();
        frame.post(() -> { if (frame != null) frame.requestApplyInsets(); });
        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true); settings.setDomStorageEnabled(true);
        settings.setAllowContentAccess(false); settings.setAllowFileAccess(false);
        settings.setGeolocationEnabled(false); settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        CookieManager.getInstance().setAcceptCookie(false);
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) { return true; }
            @Override public void onPageFinished(WebView view, String url) {
                pageReady = true;
                pushInsetsToWeb();
                if (frame != null) frame.requestApplyInsets();
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                Uri u = request.getUrl();
                String path = u.getPath();
                boolean local = ORIGIN.equals(u.getScheme()+"://"+u.getAuthority()) && "GET".equals(request.getMethod());
                if (local && !request.isForMainFrame() && path != null && path.startsWith("/prints/")) {
                    String id = path.substring("/prints/".length());
                    try {
                        return new WebResourceResponse(store.printMime(id), null, 200, "OK",
                                java.util.Collections.singletonMap("Cache-Control", "no-store"), store.openPrint(id));
                    } catch (IOException ignored) { /* Deny missing or unpublished prints. */ }
                }
                if (local && ("/index.html".equals(path) || "/style.css".equals(path) || "/app.js".equals(path))) {
                    try {
                        String mime = path.endsWith("html") ? "text/html" : path.endsWith("css") ? "text/css" : "application/javascript";
                        return new WebResourceResponse(mime, "UTF-8", getAssets().open(path.substring(1)));
                    } catch (IOException ignored) { }
                }
                return new WebResourceResponse("text/plain","UTF-8",403,"Unavailable",null,new ByteArrayInputStream(new byte[0]));
            }
        });
        web.addJavascriptInterface(new Bridge(),"Permuse");
        if (Build.VERSION.SDK_INT >= 33) {
            backCallback = this::handleBackPressed;
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    OnBackInvokedDispatcher.PRIORITY_DEFAULT, backCallback);
        }
        web.loadUrl(ORIGIN+"/index.html");
    }

    @SuppressWarnings("deprecation")
    private void configureEdgeToEdge() {
        Window window = getWindow();
        if (Build.VERSION.SDK_INT >= 30) {
            WindowManager.LayoutParams lp = window.getAttributes();
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
            window.setAttributes(lp);
            window.setDecorFitsSystemWindows(false);
        } else {
            if (Build.VERSION.SDK_INT >= 28) {
                WindowManager.LayoutParams lp = window.getAttributes();
                lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
                window.setAttributes(lp);
            }
            window.getDecorView().setSystemUiVisibility(
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            );
        }
        if (Build.VERSION.SDK_INT < 35) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_TRANSLUCENT_STATUS | WindowManager.LayoutParams.FLAG_TRANSLUCENT_NAVIGATION);
            window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS);
            window.setStatusBarColor(Color.TRANSPARENT);
            window.setNavigationBarColor(Color.TRANSPARENT);
        }
        if (Build.VERSION.SDK_INT >= 29) {
            window.setStatusBarContrastEnforced(false);
            window.setNavigationBarContrastEnforced(false);
        }
    }

    private void applyDarkBarIconAppearance() {
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController controller = getWindow().getInsetsController();
            if (controller != null) {
                controller.setSystemBarsAppearance(
                    0,
                    WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
                );
            }
        }
    }

    @SuppressWarnings("deprecation")
    private void installInsetListeners() {
        if (Build.VERSION.SDK_INT >= 30) {
            frame.setOnApplyWindowInsetsListener((v, insets) -> {
                applyInsetsApi30(insets, !imeAnimating);
                return WindowInsets.CONSUMED;
            });
            frame.setWindowInsetsAnimationCallback(new WindowInsetsAnimation.Callback(WindowInsetsAnimation.Callback.DISPATCH_MODE_STOP) {
                @Override public void onPrepare(WindowInsetsAnimation animation) {
                    if ((animation.getTypeMask() & WindowInsets.Type.ime()) != 0) imeAnimating = true;
                }
                @Override public WindowInsets onProgress(WindowInsets insets, List<WindowInsetsAnimation> running) {
                    applyInsetsApi30(insets, true);
                    return insets;
                }
                @Override public void onEnd(WindowInsetsAnimation animation) {
                    if ((animation.getTypeMask() & WindowInsets.Type.ime()) != 0) {
                        imeAnimating = false;
                        if (frame != null) {
                            WindowInsets rootInsets = frame.getRootWindowInsets();
                            if (rootInsets != null) applyInsetsApi30(rootInsets, true);
                            frame.requestApplyInsets();
                        }
                    }
                }
            });
        } else {
            frame.setOnApplyWindowInsetsListener((v, insets) -> {
                applyInsetsLegacy(v, insets);
                WindowInsets consumed = insets.consumeSystemWindowInsets();
                if (Build.VERSION.SDK_INT >= 28) {
                    consumed = consumed.consumeDisplayCutout();
                }
                return consumed;
            });
            legacyLayoutListener = () -> {
                if (frame != null) {
                    WindowInsets rootInsets = frame.getRootWindowInsets();
                    if (rootInsets != null) applyInsetsLegacy(frame, rootInsets);
                }
            };
            frame.getViewTreeObserver().addOnGlobalLayoutListener(legacyLayoutListener);
        }
    }

    private void applyInsetsApi30(WindowInsets insets, boolean includeIme) {
        if (Build.VERSION.SDK_INT < 30) return;
        android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
        int nextImeBottom = imeBottomPx;
        boolean nextImeVisible = imeVisible;
        if (includeIme) {
            android.graphics.Insets ime = insets.getInsets(WindowInsets.Type.ime());
            nextImeVisible = insets.isVisible(WindowInsets.Type.ime()) || ime.bottom > 0;
            nextImeBottom = nextImeVisible ? Math.max(ime.bottom, bars.bottom) : 0;
        }
        updateInsets(bars.top, bars.right, bars.bottom, bars.left, nextImeBottom, nextImeVisible);
    }

    @SuppressWarnings("deprecation")
    private void applyInsetsLegacy(View v, WindowInsets insets) {
        int sysTop = insets.getSystemWindowInsetTop();
        int sysRight = insets.getSystemWindowInsetRight();
        int sysBottom = insets.getSystemWindowInsetBottom();
        int sysLeft = insets.getSystemWindowInsetLeft();
        int stableBottom = insets.getStableInsetBottom();
        int cutTop = 0, cutRight = 0, cutBottom = 0, cutLeft = 0;
        if (Build.VERSION.SDK_INT >= 28) {
            DisplayCutout cut = insets.getDisplayCutout();
            if (cut != null) {
                cutTop = cut.getSafeInsetTop();
                cutRight = cut.getSafeInsetRight();
                cutBottom = cut.getSafeInsetBottom();
                cutLeft = cut.getSafeInsetLeft();
            }
        }
        int top = Math.max(sysTop, cutTop);
        int right = Math.max(sysRight, cutRight);
        int left = Math.max(sysLeft, cutLeft);
        int imeThreshold = Math.round(80f * getResources().getDisplayMetrics().density);
        View decor = getWindow().getDecorView();
        int decorH = decor != null ? decor.getHeight() : 0;
        int frameH = v.getHeight();
        int resizedByOs = (decorH > 0 && frameH > 0) ? Math.max(0, decorH - frameH) : 0;
        int occludedByFrame = 0;
        if (frameH > 0) {
            v.getWindowVisibleDisplayFrame(visibleFrame);
            v.getLocationOnScreen(frameLocation);
            int frameBottomOnScreen = frameLocation[1] + frameH;
            if (visibleFrame.bottom > 0 && visibleFrame.bottom <= frameBottomOnScreen) {
                occludedByFrame = Math.max(0, frameBottomOnScreen - visibleFrame.bottom);
            }
        }
        boolean imeFromResize = resizedByOs > imeThreshold;
        int candidateBottom = Math.max(sysBottom, occludedByFrame);
        boolean imeInInsets = !imeFromResize && candidateBottom > stableBottom + imeThreshold;
        boolean imeShown = imeFromResize || imeInInsets;
        int navBottom = imeInInsets ? Math.max(stableBottom, cutBottom) : Math.max(sysBottom, cutBottom);
        int imeBottom = imeInInsets ? Math.max(candidateBottom, navBottom) : 0;
        updateInsets(top, right, navBottom, left, imeBottom, imeShown);
    }

    private void updateInsets(int top, int right, int bottom, int left, int imeBottom, boolean imeShown) {
        if (hasInsets && top == insetTopPx && right == insetRightPx && bottom == insetBottomPx
            && left == insetLeftPx && imeBottom == imeBottomPx && imeShown == imeVisible) {
            return;
        }
        hasInsets = true;
        insetTopPx = top;
        insetRightPx = right;
        insetBottomPx = bottom;
        insetLeftPx = left;
        imeBottomPx = imeBottom;
        imeVisible = imeShown;
        pushInsetsToWeb();
    }

    private void pushInsetsToWeb() {
        if (!pageReady || !hasInsets || isDestroyed() || web == null) return;
        float density = Math.max(0.5f, getResources().getDisplayMetrics().density);
        String js = "window.permuseInsets && window.permuseInsets("
            + insetTopPx + "," + insetRightPx + "," + insetBottomPx + ","
            + insetLeftPx + "," + imeBottomPx + "," + imeVisible + "," + density + ")";
        web.evaluateJavascript(js, null);
    }

    private final class Bridge {
        @JavascriptInterface public void invoke(String raw) {
            try {
                if (raw == null || raw.length() > 160000) return;
                JSONObject call = new JSONObject(raw);
                int id = call.getInt("id");
                if (id <= 0) return;
                String op = call.getString("op");
                JSONObject args = call.optJSONObject("args");
                if (args == null) return;
                runOnUiThread(() -> handle(id,op,args));
            } catch (JSONException ignored) { }
        }
    }

    private void handle(int id, String op, JSONObject args) {
        if (isDestroyed() || isFinishing()) return;
        try {
            switch (op) {
            case "state": pageReady = true; pushInsetsToWeb(); result(id,true,store.state()); return;
            case "cancel": stopWork(); result(id,true,true); return;
            case "setLocation":
                if (!args.getBoolean("enabled")) stopWork();
                result(id,true,store.setLocation(args.getBoolean("enabled"))); return;
            case "removePhoto":
                if (active != -1) throw new IOException("Finish the current request first.");
                if (photo != null && !photo.id.equals(args.optString("photoId"))) throw new IOException("The attached photo changed.");
                photo = null;
                result(id,true,true); return;
            case "pickPhoto":
                if (active != -1 || !foreground || photo != null) throw new IOException("Finish the current action or remove the existing photo first.");
                JSONObject destination = store.state();
                pickerThread = args.optString("threadId");
                pickerBase = destination.optString("base");
                pickerModel = destination.optString("model");
                if (pickerBase.isEmpty() || pickerModel.isEmpty()) throw new IOException("Choose a chat provider and vision model first.");
                if (store.supportsImages(pickerModel) == Boolean.FALSE) {
                    throw new IOException(pickerModel + " reports no image input. Choose a vision-capable model in Providers.");
                }
                active = id;
                startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("image/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true), PICK_PHOTO);
                return;
            case "deleteThread":
                if (active != -1) throw new IOException("Finish or stop the current request first.");
                result(id,true,store.deleteThread(args.getString("id"))); return;
            case "loadPrints":
                if (active != -1) throw new IOException("Finish or stop the current request first.");
                active = id;
                start(id, () -> store.loadPrints());
                return;
            case "clearPrints":
                if (active != -1) throw new IOException("Finish or stop the current request first.");
                active = id;
                start(id, store::clearPrints);
                return;
            case "exportPrint":
                if (active != -1) throw new IOException("Finish or stop the current request first.");
                String printId = args.getString("id");
                String mime = store.printMime(printId);
                String extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime);
                String suffix = (extension == null || extension.isEmpty()) ? "png" : extension;
                startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(mime).putExtra(Intent.EXTRA_TITLE, "permuse-print." + suffix), EXPORT_PRINT);
                exportingPrint = printId;
                active = id;
                return;
            case "checkModel":
                if (active != -1) throw new IOException("Finish or stop the current request first.");
                active = id;
                start(id, () -> store.checkModel(args));
                return;
            case "saveProvider": case "models": case "image": case "send": break;
            default: throw new IOException("Unknown action.");
            }
            if (active != -1) throw new IOException("Finish or stop the current request first.");
            active = id;
            final String text = args.optString("text").trim();
            final ChatPhoto attachment = "send".equals(op) ? photo : null;
            if ("send".equals(op) && (attachment != null || args.has("photoId"))) {
                if (attachment == null || !attachment.id.equals(args.optString("photoId"))) {
                    throw new IOException("Check the attached photo before sending.");
                }
            }
            if ("send".equals(op) && attachment != null && store.supportsImages(store.state().optString("model")) == Boolean.FALSE) {
                throw new IOException("The selected model reports no image input. Choose a vision model or remove the photo.");
            }
            if ("send".equals(op) && store.autoLocation() && LocalWeather.isLocalQuestion(text)) {
                if (store.state().optString("base").isEmpty()) throw new IOException("Connect a provider before sending.");
                weather.locate(foreground, (location, error) -> {
                    if (active != id) return;
                    if (error != null) { active = -1; result(id,false,error); return; }
                    start(id, () -> {
                        String live = weather.conditions(location);
                        if (Thread.currentThread().isInterrupted() || !store.autoLocation() || !locationAllowed()) throw new IOException("Location lookup stopped.");
                        return store.send(args.optString("threadId"),text,live,attachment);
                    });
                });
                return;
            }
            start(id, () -> {
                switch (op) {
                case "saveProvider": return store.saveProvider(args);
                case "models": return store.models();
                case "image": return store.image(args);
                default: return store.send(args.optString("threadId"),text,"",attachment);
                }
            });
        } catch (Exception e) { if (active == id) active = -1; result(id,false,safe(e)); }
    }

    @Override protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        // The system can kill this activity while a document picker is open.
        if (active != -1 && (pickerThread != null || exportingPrint != null)) {
            out.putInt("activeRequest", active);
            if (pickerThread != null) {
                out.putString("pickerThread", pickerThread);
                out.putString("pickerBase", pickerBase);
                out.putString("pickerModel", pickerModel);
            }
            if (exportingPrint != null) out.putString("exportingPrint", exportingPrint);
        }
    }

    @Override protected void onRestoreInstanceState(Bundle saved) {
        super.onRestoreInstanceState(saved);
        if (saved != null && saved.containsKey("activeRequest")) {
            active = saved.getInt("activeRequest");
            pickerThread = saved.getString("pickerThread");
            pickerBase = saved.getString("pickerBase");
            pickerModel = saved.getString("pickerModel");
            exportingPrint = saved.getString("exportingPrint");
        }
    }

    @Override protected void onActivityResult(int request, int resultCode, Intent data) {
        super.onActivityResult(request, resultCode, data);
        if (request == EXPORT_PRINT && active != -1 && exportingPrint != null) {
            String printId = exportingPrint;
            exportingPrint = null;
            Uri target = data == null ? null : data.getData();
            if (resultCode != RESULT_OK || target == null || !"content".equals(target.getScheme())) {
                finish(active, true, false);
                return;
            }
            start(active, () -> {
                try (InputStream input = store.openPrint(printId);
                     OutputStream output = getContentResolver().openOutputStream(target, "wt")) {
                    if (output == null) throw new IOException("Cannot open the selected destination.");
                    byte[] buffer = new byte[32768];
                    int count;
                    while ((count = input.read(buffer)) != -1) {
                        if (Thread.currentThread().isInterrupted()) throw new IOException("Export stopped.");
                        output.write(buffer, 0, count);
                    }
                }
                return true;
            });
            return;
        }
        if (request != PICK_PHOTO || active == -1 || pickerThread == null) return;
        final int id = active;
        final String thread = pickerThread, base = pickerBase, model = pickerModel;
        pickerThread = null;
        if (resultCode != RESULT_OK || data == null) { finish(id, true, JSONObject.NULL); return; }
        final List<Uri> uris = new ArrayList<>();
        ClipData clip = data.getClipData();
        if (clip != null) {
            if (clip.getItemCount() > ChatPhoto.MAX_PHOTOS) {
                finish(id, false, "Select up to four photos.");
                return;
            }
            for (int i = 0; i < clip.getItemCount(); i++) uris.add(clip.getItemAt(i).getUri());
        } else if (data.getData() != null) {
            uris.add(data.getData());
        }
        start(id, () -> {
            try { return new PhotoImport(getContentResolver(), uris, thread, base, model); }
            catch (Exception e) { throw e instanceof IOException ? (IOException) e : new IOException("Choose a readable still photo under 32 MB and 50 megapixels."); }
        });
    }

    boolean locationAllowed() { return checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED; }
    private void start(int id, Callable<Object> action) {
        job = io.submit(() -> {
            try { Object value = action.call(); runOnUiThread(() -> finish(id,true,value)); }
            catch (Exception e) { runOnUiThread(() -> finish(id,false,safe(e))); }
        });
    }
    private void finish(int id, boolean ok, Object value) {
        if (active != id) return;
        if (ok && value instanceof PhotoImport) {
            PhotoImport imported = (PhotoImport) value;
            try {
                value = new JSONObject().put("id", imported.photo.id).put("preview", imported.preview)
                        .put("count", imported.photo.size());
                photo = imported.photo;
            } catch (JSONException e) { ok = false; value = "Could not preview the photo."; }
        } else if (ok && value instanceof JSONObject && ((JSONObject) value).has("threadId")) {
            photo = null;
        }
        active = -1; job = null; result(id,ok,value);
    }
    private void stopWork() {
        if (active == -1) return;
        int id = active; active = -1; pickerThread = null; exportingPrint = null;
        weather.cancel(); if (job != null) job.cancel(true); store.cancel(); job = null;
        result(id,false,"Stopped by you.");
    }
    private static String safe(Exception e) {
        if (e instanceof InterruptedException || e instanceof CancellationException) return "Stopped by you.";
        return e.getMessage() == null ? "Could not complete this request." : e.getMessage();
    }
    private void result(int id, boolean ok, Object value) {
        if (isDestroyed() || web == null) return;
        String values = new JSONArray().put(id).put(ok).put(value).toString();
        web.evaluateJavascript("window.permuseResult && window.permuseResult.apply(null,"+values+")",null);
    }
    @Override public void onRequestPermissionsResult(int code,String[] permissions,int[] grants) {
        super.onRequestPermissionsResult(code,permissions,grants);
        if (code == LocalWeather.REQUEST) weather.permissionResult(foreground);
    }
    private void handleBackPressed() {
        web.evaluateJavascript("window.permuseBack ? window.permuseBack() : false", handled -> {
            if (!"true".equals(handled)) super.onBackPressed();
        });
    }
    @SuppressLint("GestureBackNavigation")
    @Override public void onBackPressed() { handleBackPressed(); }
    @Override public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applyDarkBarIconAppearance();
        if (frame != null) {
            frame.requestApplyInsets();
            frame.post(() -> { if (frame != null) frame.requestApplyInsets(); });
        }
    }
    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) {
            applyDarkBarIconAppearance();
            if (frame != null) frame.requestApplyInsets();
        }
    }
    @Override protected void onStart() { super.onStart(); foreground = true; }
    @Override protected void onStop() { foreground = false; if (weather.isLocating()) stopWork(); super.onStop(); }
    @Override protected void onDestroy() {
        if (Build.VERSION.SDK_INT >= 33 && backCallback != null) {
            getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback(backCallback);
            backCallback = null;
        }
        if (frame != null && legacyLayoutListener != null) {
            ViewTreeObserver vto = frame.getViewTreeObserver();
            if (vto != null && vto.isAlive()) vto.removeOnGlobalLayoutListener(legacyLayoutListener);
            legacyLayoutListener = null;
        }
        frame = null; photo = null;
        stopWork(); io.shutdownNow(); web.removeJavascriptInterface("Permuse"); web.destroy(); web = null; super.onDestroy();
    }
}
