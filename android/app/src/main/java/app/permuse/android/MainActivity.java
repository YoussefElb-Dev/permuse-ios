package app.permuse.android;

import android.Manifest;
import android.app.Activity;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.webkit.*;
import android.widget.FrameLayout;
import java.io.*;
import java.util.concurrent.*;
import org.json.*;

public final class MainActivity extends Activity {
    private static final String ORIGIN = "https://workspace.permuse.invalid";
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private WebView web;
    private ProviderStore store;
    private LocalWeather weather;
    private Future<?> job;
    private int active = -1;
    private boolean foreground;

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        store = new ProviderStore(this);
        weather = new LocalWeather(this);
        FrameLayout frame = new FrameLayout(this);
        web = new WebView(this);
        int graphite = Color.rgb(21,21,21);
        frame.setBackgroundColor(graphite); web.setBackgroundColor(graphite);
        getWindow().setStatusBarColor(graphite); getWindow().setNavigationBarColor(graphite);
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            frame.setOnApplyWindowInsetsListener((v,insets) -> {
                android.graphics.Insets pad = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
                v.setPadding(pad.left,pad.top,pad.right,pad.bottom); return WindowInsets.CONSUMED;
            });
        }
        frame.addView(web); setContentView(frame);
        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true); settings.setDomStorageEnabled(true);
        settings.setAllowContentAccess(false); settings.setAllowFileAccess(false);
        settings.setGeolocationEnabled(false); settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        CookieManager.getInstance().setAcceptCookie(false);
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) { return true; }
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
            case "state": result(id,true,store.state()); return;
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
    @Override protected void onStart() { super.onStart(); foreground = true; }
    @Override protected void onStop() { foreground = false; if (weather.isLocating()) stopWork(); super.onStop(); }
    @Override protected void onDestroy() {
        stopWork(); io.shutdownNow(); web.removeJavascriptInterface("Permuse"); web.destroy(); web = null; super.onDestroy();
    }
}
