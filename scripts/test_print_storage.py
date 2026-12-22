#!/usr/bin/env python3
"""Check the print gallery keeps preference metadata and native files in step.

Runs ProviderStore's real storage code on a desktop JVM with a minimal fake
android.* runtime (org.json is the only real dependency), so no device or
Android SDK is needed. Verifies that pruning the gallery deletes the orphaned
.bin files, not just their preference keys, and that loadPrints skips entries
whose bytes are gone.
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ANDROID_SRC = ROOT / "android/app/src/main/java/app/permuse/android"
STORE = ANDROID_SRC / "ProviderStore.java"
SIBLINGS = ["ChatPhoto.java", "ChatWire.java"]

FAKE_ANDROID = {
    "android/content/Context.java": """
package android.content;
public abstract class Context {
    public static final int MODE_PRIVATE = 0;
    public static final String ANDROID_KEYSTORE = "AndroidKeyStore";
    public abstract java.io.File getFilesDir();
    public abstract android.content.SharedPreferences getSharedPreferences(String name, int mode);
    public Context getApplicationContext() { return this; }
    public Object getSystemService(String name) { return null; }
}
""",
    "android/content/SharedPreferences.java": """
package android.content;
public interface SharedPreferences {
    String getString(String key, String def);
    int getInt(String key, int def);
    boolean getBoolean(String key, boolean def);
    java.util.Map<String, ?> getAll();
    Editor edit();
    interface Editor {
        Editor putString(String key, String value);
        Editor putInt(String key, int value);
        Editor putBoolean(String key, boolean value);
        Editor remove(String key);
        boolean commit();
        void apply();
    }
}
""",
    "android/content/ContentResolver.java": """
package android.content;
public class ContentResolver {}
""",
    "android/util/Base64.java": """
package android.util;
public final class Base64 {
    public static final int DEFAULT = 0;
    public static final int NO_WRAP = 2;
    public static byte[] decode(String text, int flags) { return java.util.Base64.getMimeDecoder().decode(text); }
    public static String encodeToString(byte[] bytes, int flags) { return java.util.Base64.getEncoder().encodeToString(bytes); }
}
""",
    "android/security/keystore/KeyGenParameterSpec.java": """
package android.security.keystore;
public final class KeyGenParameterSpec implements java.security.spec.AlgorithmParameterSpec {
    public static final class Builder {
        public Builder(String alias, int purpose) {}
        public Builder setBlockModes(String... modes) { return this; }
        public Builder setEncryptionPaddings(String... paddings) { return this; }
        public Builder setKeySize(int size) { return this; }
        public Builder setUserAuthenticationRequired(boolean required) { return this; }
        public Builder setRandomizedEncryptionRequired(boolean required) { return this; }
        public KeyGenParameterSpec build() { return new KeyGenParameterSpec(); }
    }
}
""",
    "android/security/keystore/KeyProperties.java": """
package android.security.keystore;
public final class KeyProperties {
    public static final String KEY_ALGORITHM_AES = "AES";
    public static final String BLOCK_MODE_GCM = "GCM";
    public static final String ENCRYPTION_PADDING_NONE = "NoPadding";
    public static final int PURPOSE_ENCRYPT = 1;
    public static final int PURPOSE_DECRYPT = 2;
}
""",
}

FAKE_VISION_PROBE = """
package app.permuse.android;
/** Desktop stand-in: the real probe draws digits on an Android Bitmap. */
final class VisionProbe {
    private VisionProbe() { }
    static String digitsBase64(String digits) { return java.util.Base64.getEncoder().encodeToString(("jpeg:" + digits).getBytes()); }
}
"""

HARNESS = """
package app.permuse.android;

import android.content.Context;
import android.content.SharedPreferences;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.util.*;

public final class PrintStorageCheck {
    static final class FakeEditor implements SharedPreferences.Editor {
        private final FakePrefs prefs;
        private final Map<String, Object> pending = new LinkedHashMap<>();
        private final Set<String> removed = new HashSet<>();
        FakeEditor(FakePrefs prefs) { this.prefs = prefs; }
        public SharedPreferences.Editor putString(String k, String v) { pending.put(k, v); return this; }
        public SharedPreferences.Editor putInt(String k, int v) { pending.put(k, v); return this; }
        public SharedPreferences.Editor putBoolean(String k, boolean v) { pending.put(k, v); return this; }
        public SharedPreferences.Editor remove(String k) { removed.add(k); return this; }
        public boolean commit() { apply(); boolean ok = !prefs.failNext; prefs.failNext = false; return ok; }
        public void apply() {
            for (String k : removed) prefs.values.remove(k);
            for (Map.Entry<String, Object> e : pending.entrySet()) prefs.values.put(e.getKey(), e.getValue());
            pending.clear(); removed.clear();
        }
    }

    static final class FakePrefs implements SharedPreferences {
        boolean failNext;
        final Map<String, Object> values = new HashMap<>();
        public String getString(String k, String d) { Object v = values.get(k); return v instanceof String ? (String) v : d; }
        public int getInt(String k, int d) { Object v = values.get(k); return v instanceof Integer ? (Integer) v : d; }
        public boolean getBoolean(String k, boolean d) { Object v = values.get(k); return v instanceof Boolean ? (Boolean) v : d; }
        public Map<String, ?> getAll() { return new HashMap<>(values); }
        public SharedPreferences.Editor edit() { return new FakeEditor(this); }
    }

    static final class FakeContext extends Context {
        final File files;
        final FakePrefs prefs = new FakePrefs();
        FakeContext(File files) { this.files = files; }
        public File getFilesDir() { return files; }
        public SharedPreferences getSharedPreferences(String name, int mode) { return prefs; }
    }

    static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    public static void main(String[] args) throws Exception {
        File root = new File(args[0]);
        FakeContext context = new FakeContext(root);
        ProviderStore store = new ProviderStore(context);
        File dir = new File(root, "prints");
        String two = Base64.getEncoder().encodeToString(new byte[]{1, 2, 3});

        // Simulate the legacy metadata + .bin format, including a stray file.
        dir.mkdirs();
        java.nio.file.Files.write(new File(dir, "aaa.bin").toPath(), new byte[]{1, 2, 3});
        File stray = new File(dir, "ccc.bin");
        java.nio.file.Files.write(stray.toPath(), new byte[]{9});
        context.prefs.edit().putString("prints_json", new JSONArray().put(new JSONObject().put("id", "aaa")).toString()).commit();
        JSONObject saved = store.addPrint("p", "model", "image/png", two);
        String id = saved.getString("id");
        check(!stray.exists() && !saved.has("base64"), "prune stray files and return metadata only");
        JSONArray loaded = new ProviderStore(context).loadPrints();
        check(loaded.length() == 2 && id.equals(loaded.getJSONObject(0).getString("id")), "newest first after reopening");
        try (java.io.InputStream bytes = store.openPrint(id)) {
            check(Arrays.equals(bytes.readAllBytes(), new byte[]{1, 2, 3}), "native bytes round trip");
        }
        try { store.openPrint("../aaa"); throw new AssertionError("invalid id accepted"); }
        catch (java.io.IOException expected) { }
        for (String bad : new String[]{"!", "AQ!I=", ""}) {
            try { store.addPrint("p", "model", "image/png", bad); throw new AssertionError("invalid bytes saved"); }
            catch (IllegalArgumentException | java.io.IOException expected) { }
            check(store.loadPrints().length() == 2, "failed save preserves existing prints");
        }
        context.prefs.failNext = true;
        try { store.addPrint("p", "model", "image/png", two); throw new AssertionError("commit failure ignored"); }
        catch (java.io.IOException expected) { }
        check(store.loadPrints().length() == 2 && dir.list().length == 2, "failed commit rolled back");
        for (int i = 0; i < 11; i++) store.addPrint("p", "model", "image/png", two);
        check(store.loadPrints().length() == 12 && dir.list().length == 12, "bounded files and metadata");
        check(!new File(dir, "aaa.bin").exists() && new File(dir, id + ".bin").isFile(), "only oldest pruned");
        new File(dir, id + ".bin").delete();
        check(store.loadPrints().length() == 11, "missing bytes skipped");
        context.prefs.failNext = true;
        try { store.clearPrints(); throw new AssertionError("failed clear reported success"); }
        catch (java.io.IOException expected) { }
        check(store.loadPrints().length() == 11, "failed clear keeps gallery");
        store.clearPrints();
        check(store.loadPrints().length() == 0 && dir.list().length == 0, "clear removes files and metadata");
        System.out.println("Pass: legacy prints, native streaming, invalid input, rollback, eviction, missing bytes, clear");
    }
}
"""


def find_jar(*patterns):
    explicit = os.environ.get("ORG_JSON_JAR")
    if explicit and Path(explicit).is_file():
        return Path(explicit)
    roots = [Path(os.environ.get("LOCALAPPDATA", "")) / "PermuseBuild", Path.home() / ".gradle"]
    for root in roots:
        if not root.is_dir():
            continue
        for pattern in patterns:
            hits = sorted(root.rglob(pattern))
            if hits:
                return hits[0]
    return None


def main():
    javac = shutil.which("javac")
    java = shutil.which("java")
    json_jar = find_jar("json.jar", "json-2*.jar")
    if not (javac and java and json_jar):
        print("Print storage check requires a JDK on PATH and ORG_JSON_JAR pointing to org.json.", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        sources = []
        for relative, text in FAKE_ANDROID.items():
            target = work / "src" / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding="utf-8")
            sources.append(str(target))
        harness = work / "src" / "app" / "permuse" / "android" / "PrintStorageCheck.java"
        harness.parent.mkdir(parents=True, exist_ok=True)
        harness.write_text(HARNESS, encoding="utf-8")
        probe = harness.parent / "VisionProbe.java"
        probe.write_text(FAKE_VISION_PROBE, encoding="utf-8")
        sources += [str(harness), str(probe), str(STORE)] + [str(ANDROID_SRC / name) for name in SIBLINGS]
        classes = work / "classes"
        classes.mkdir()
        compile_cmd = [javac, "-nowarn", "-encoding", "UTF-8", "-cp", str(json_jar), "-d", str(classes)] + sources
        subprocess.run(compile_cmd, check=True)
        separator = ";" if os.name == "nt" else ":"
        subprocess.run([java, "-cp", f"{classes}{separator}{json_jar}", "app.permuse.android.PrintStorageCheck", str(work / "files")], check=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
