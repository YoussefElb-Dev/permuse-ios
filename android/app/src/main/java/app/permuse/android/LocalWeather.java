package app.permuse.android;

import android.Manifest;
import android.location.*;
import android.os.*;
import org.json.*;
import javax.net.ssl.HttpsURLConnection;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.regex.Pattern;

/** One foreground, coarse fix per weather question. Never registers a background service. */
final class LocalWeather implements LocationListener {
    static final int REQUEST = 81;
    private static final String DENIED = "To check local weather, allow approximate location in Settings → Apps → Permuse → Permissions → Location, then ask again.";
    private static final Pattern WEATHER = Pattern.compile("\\b(weather|forecast|raining|snowing|rain|snow|temperature|umbrella|sunny|windy)\\b|\\b(hot|cold|warm|chilly|freezing)\\b.*\\boutside\\b");
    private final MainActivity app;
    private final LocationManager manager;
    private final Handler main = new Handler(Looper.getMainLooper());
    private Callback pending;
    private final Runnable timeout = () -> done(null,"No recent location was available. Check Location Services and ask again.");
    private volatile HttpsURLConnection request;
    interface Callback { void ready(Location location, String error); }
    LocalWeather(MainActivity app) { this.app=app; manager=app.getSystemService(LocationManager.class); }

    static boolean isLocalQuestion(String text) {
        String t=text.trim().toLowerCase(Locale.ROOT).replace('’','\'');
        if (!WEATHER.matcher(t).find()) return false;
        if (t.matches("(?s)^(write|draw|translate|define|explain|debug|implement|code|create|simulate)\\b.*")) return false;
        return !Pattern.compile("\\b(?:in|for|at)\\s+(?!(?:my|our|this|the next|today|tomorrow|tonight|here|the morning|the afternoon|the evening)\\b)[a-z\\p{L}]+").matcher(t).find();
    }
    boolean isLocating() { return pending != null; }
    void locate(boolean foreground, Callback cb) {
        pending=cb;
        if (!foreground) { done(null,"Open Permuse to check local weather."); return; }
        if (!app.locationAllowed()) { app.requestPermissions(new String[]{Manifest.permission.ACCESS_COARSE_LOCATION},REQUEST); return; }
        acquire();
    }
    void permissionResult(boolean foreground) {
        if (pending==null) return;
        if (!app.locationAllowed()) done(null,DENIED);
        else if (!foreground) done(null,"Open Permuse to check local weather.");
        else acquire();
    }
    private static boolean recent(Location l) {
        if (l==null || !l.hasAccuracy()) return false;
        long age=(SystemClock.elapsedRealtimeNanos()-l.getElapsedRealtimeNanos())/1000000;
        return age>=0 && age<180000;
    }
    private void acquire() {
        if (manager==null) { done(null,"Location Services are unavailable."); return; }
        try {
            List<String> enabled=manager.getProviders(true);
            boolean listening=false;
            for (String p : new String[]{"fused", LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER}) {
                if (!enabled.contains(p)) continue;
                try {
                    Location last=manager.getLastKnownLocation(p);
                    if (recent(last)) { done(last,null); return; }
                    manager.requestLocationUpdates(p,0L,0f,this,Looper.getMainLooper()); listening=true;
                } catch (SecurityException | IllegalArgumentException ignored) { /* A provider may require precise access. */ }
            }
            if (!listening) { done(null,"Turn on Location Services to check local weather."); return; }
            main.postDelayed(timeout,15000);
        } catch (SecurityException e) { done(null,DENIED); }
    }
    private void done(Location location,String error) {
        Callback cb=pending; pending=null; main.removeCallbacks(timeout);
        if (manager!=null) try { manager.removeUpdates(this); } catch (SecurityException ignored) { }
        if (cb!=null) cb.ready(location,error);
    }
    void cancel() { done(null,"Location lookup stopped."); HttpsURLConnection conn=request; if (conn!=null) conn.disconnect(); }
    @Override public void onLocationChanged(Location l) { if (recent(l)) done(l,null); }
    @Override public void onProviderEnabled(String provider) { }
    @Override public void onProviderDisabled(String provider) { }
    @Override public void onStatusChanged(String p,int status,Bundle extras) { }

    String conditions(Location fix) throws Exception {
        if (Thread.currentThread().isInterrupted() || !app.locationAllowed()) throw new IOException(DENIED);
        String coords=String.format(Locale.US,"latitude=%.2f&longitude=%.2f",fix.getLatitude(),fix.getLongitude());
        URL url=new URL("https://api.open-meteo.com/v1/forecast?"+coords+"&current=temperature_2m,apparent_temperature,weather_code,relative_humidity_2m,wind_speed_10m&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&forecast_days=1&timezone=auto");
        HttpsURLConnection c=(HttpsURLConnection)url.openConnection(); request=c;
        try {
            c.setInstanceFollowRedirects(false); c.setUseCaches(false); c.setConnectTimeout(8000); c.setReadTimeout(8000);
            if(c.getResponseCode()!=200) throw new IOException();
            ByteArrayOutputStream bytes=new ByteArrayOutputStream();
            try (InputStream body=c.getInputStream()) { byte[] buf=new byte[2048]; int n;
                while((n=body.read(buf))!=-1){ if(bytes.size()+n>65536 || Thread.currentThread().isInterrupted()) throw new IOException(); bytes.write(buf,0,n); }
            }
            JSONObject data=new JSONObject(bytes.toString(StandardCharsets.UTF_8.name()));
            JSONObject cur=data.getJSONObject("current"), daily=data.getJSONObject("daily");
            return String.format(Locale.US,"Current local weather supplied by the phone (Open-Meteo, %s, %s). Approximate location %.2f, %.2f. Temperature %.1f °C, feels like %.1f °C, WMO weather code %d, humidity %d%%, wind %.1f km/h. Today's high %.1f °C, low %.1f °C, precipitation chance %d%%.", cur.getString("time"),data.getString("timezone"),fix.getLatitude(),fix.getLongitude(),cur.getDouble("temperature_2m"),cur.getDouble("apparent_temperature"),cur.getInt("weather_code"),cur.getInt("relative_humidity_2m"),cur.getDouble("wind_speed_10m"),daily.getJSONArray("temperature_2m_max").getDouble(0),daily.getJSONArray("temperature_2m_min").getDouble(0),daily.getJSONArray("precipitation_probability_max").getInt(0));
        } catch (IOException | JSONException e) { throw new IOException("Live weather is unavailable. Check your connection and try again."); }
        finally { request=null; c.disconnect(); }
    }
}
