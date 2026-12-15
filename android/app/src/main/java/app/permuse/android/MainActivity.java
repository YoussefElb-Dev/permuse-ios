package app.permuse.android;

import android.Manifest;
import android.app.Activity;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Rect;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.webkit.*;
import android.widget.FrameLayout;
import java.io.*;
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
    private int insetTopPx, insetRightPx, insetBottomPx, insetLeftPx, imeBottomPx;
    private boolean imeVisible;
    private boolean hasInsets;
    private boolean pageReady;
    private boolean imeAnimating;
    private final Rect visibleFrame = new Rect();
    private final int[] frameLocation = new int[2];
    private ViewTreeObserver.OnGlobalLayoutListener legacyLayoutListener;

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
                if (ORIGIN.equals(u.getScheme()+"://"+u.getAuthority()) && "GET".equals(request.getMethod()) &&
                    ("/index.html".equals(path) || "/style.css".equals(path) || "/app.js".equals(path))) {
                    try {
                        String mime = path.endsWith("html") ? "text/html" : path.endsWith("css") ? "text/css" : "application/javascript";
                        return new WebResourceResponse(mime, "UTF-8", getAssets().open(path.substring(1)));
                    } catch (IOException ignored) { }
                }
                return new WebResourceResponse("text/plain","UTF-8",403,"Unavailable",null,new ByteArrayInputStream(new byte[0]));
            }
        });
        web.addJavascriptInterface(new Bridge(),"Permuse");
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
                int id = call.getInt("id"); String op = call.getString("op"); JSONObject args = call.getJSONObject("args");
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
            case "deleteThread":
                if (active != -1) throw new IOException("Finish or stop the current request first.");
                result(id,true,store.deleteThread(args.getString("id"))); return;
            case "saveProvider": case "models": case "image": case "send": break;
            default: throw new IOException("Unknown action.");
            }
            if (active != -1) throw new IOException("Finish or stop the current request first.");
            active = id;
            final String text = args.optString("text").trim();
            if ("send".equals(op) && store.autoLocation() && LocalWeather.isLocalQuestion(text)) {
                if (store.state().optString("base").isEmpty()) throw new IOException("Connect a provider before sending.");
                weather.locate(foreground, (location, error) -> {
                    if (active != id) return;
                    if (error != null) { active = -1; result(id,false,error); return; }
                    start(id, () -> {
                        String live = weather.conditions(location);
                        if (Thread.currentThread().isInterrupted() || !store.autoLocation() || !locationAllowed()) throw new IOException("Location lookup stopped.");
                        return store.send(args.optString("threadId"),text,live);
                    });
                });
                return;
            }
            start(id, () -> {
                switch (op) {
                case "saveProvider": return store.saveProvider(args);
                case "models": return store.models();
                case "image": return store.image(args);
                default: return store.send(args.optString("threadId"),text,"");
                }
            });
        } catch (Exception e) { if (active == id) active = -1; result(id,false,safe(e)); }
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
        active = -1; job = null; result(id,ok,value);
    }
    private void stopWork() {
        if (active == -1) return;
        int id = active; active = -1;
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
    @Override public void onBackPressed() {
        web.evaluateJavascript("window.permuseBack ? window.permuseBack() : false", handled -> {
            if (!"true".equals(handled)) super.onBackPressed();
        });
    }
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
        if (frame != null && legacyLayoutListener != null) {
            ViewTreeObserver vto = frame.getViewTreeObserver();
            if (vto != null && vto.isAlive()) vto.removeOnGlobalLayoutListener(legacyLayoutListener);
            legacyLayoutListener = null;
        }
        frame = null;
        stopWork(); io.shutdownNow(); web.removeJavascriptInterface("Permuse"); web.destroy(); web = null; super.onDestroy();
    }
}
