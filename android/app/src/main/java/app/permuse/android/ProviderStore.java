package app.permuse.android;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.net.URL;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CancellationException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Pattern;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLException;

/**
 * Thread-safe local store and direct HTTPS client for OpenAI-compatible providers.
 * Stores encrypted API keys via Android Keystore AES/GCM and short local history
 * in app-private SharedPreferences.
 */
public final class ProviderStore {

    private static final String PREFS_NAME = "permuse_provider_store";
    private static final String KEY_NAME = "provider_name";
    private static final String KEY_BASE = "provider_base";
    private static final String KEY_MODEL = "provider_model";
    private static final String KEY_IMAGE_MODEL = "provider_image_model";
    private static final String KEY_ENC_IV = "provider_key_iv";
    private static final String KEY_ENC_CT = "provider_key_ct";
    private static final String KEY_AUTO_LOCATION = "auto_location";
    private static final String KEY_THREADS = "threads_json";
    private static final String KEY_MODEL_CAPS = "model_capabilities_json";
    private static final String KEY_READ_TIMEOUT = "provider_read_timeout";
    private static final String KEY_PRINTS = "prints_json";
    private static final String PRINT_PREFIX = "print_";
    private static final int MAX_PRINTS = 12;

    private static final String ANDROID_KEYSTORE = "AndroidKeyStore";
    private static final String KEYSTORE_ALIAS = "app.permuse.android.provider_key_v1";
    private static final String AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding";
    private static final int GCM_TAG_BITS = 128;

    private static final int CONNECT_TIMEOUT_MS = 15_000;
    private static final int IMAGE_READ_TIMEOUT_MS = 120_000;

    private static final int MAX_JSON_RESPONSE_BYTES = 2 * 1024 * 1024;
    private static final int MAX_IMAGE_RESPONSE_BYTES = 20 * 1024 * 1024;
    private static final int MAX_ERROR_RESPONSE_BYTES = 64 * 1024;

    private static final int MAX_THREADS = 30;
    private static final int MAX_MESSAGES_PER_THREAD = 40;
    private static final int MAX_PHOTO_TURNS = 3;
    private static final int MAX_CONTEXT_MESSAGES = 24;
    private static final int MAX_PROMPT_CHARS = 32_000;
    private static final int MAX_IMAGE_PROMPT_CHARS = 4_000;
    private static final int MAX_LIVE_CONTEXT_CHARS = 4_000;
    private static final int MAX_STORED_MESSAGE_CHARS = 16_000;
    private static final int MAX_BASE_URL_CHARS = 512;
    private static final int MAX_API_KEY_CHARS = 4_096;

    private static final Pattern SECRET_REDACT_PATTERN =
            Pattern.compile("(?i)(bearer\\s+[a-z0-9._\\-]+|sk-[a-z0-9_\\-]{8,})");

    private final SharedPreferences prefs;
    private final Context appContext;
    private final Object stateLock = new Object();
    private final Object cryptoLock = new Object();
    private final Object requestLock = new Object();
    private final Set<RequestToken> activeRequests = new HashSet<>();

    public ProviderStore(Context context) {
        Objects.requireNonNull(context, "context");
        Context appContext = context.getApplicationContext();
        this.appContext = appContext != null ? appContext : context;
        this.prefs = this.appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    public JSONObject state() throws Exception {
        synchronized (stateLock) {
            return buildStateLocked();
        }
    }

    public JSONObject saveProvider(JSONObject args) throws Exception {
        if (args == null) {
            throw new IllegalArgumentException("Provider settings are required.");
        }
        synchronized (stateLock) {
            String name = clampString(args.optString("name", "").trim(), 120);
            String rawBase = args.optString("base", "").trim();
            String model = clampString(args.optString("model", "").trim(), 200);
            String imageModel = clampString(args.optString("imageModel", "").trim(), 200);

            boolean hasKeyField = args.has("key") && !args.isNull("key");
            String incomingKey = hasKeyField ? args.optString("key", "").trim() : null;

            String normalizedBase;
            if (rawBase.isEmpty()) {
                if (hasKeyField && incomingKey != null && incomingKey.isEmpty()
                        && prefs.getString(KEY_BASE, "").isEmpty()) {
                    normalizedBase = "";
                } else {
                    throw new IllegalArgumentException("Provider base URL must start with https://.");
                }
            } else {
                normalizedBase = validateAndNormalizeBase(rawBase);
            }

            SharedPreferences.Editor editor = prefs.edit();
            boolean destinationChanged = !normalizedBase.equals(prefs.getString(KEY_BASE, ""));
            if (destinationChanged) {
                editor.remove(KEY_ENC_IV);
                editor.remove(KEY_ENC_CT);
                // Model capability metadata belongs to the provider that returned it.
                // Keeping it after an endpoint change can incorrectly block image input
                // when two providers expose the same model ID with different features.
                editor.remove(KEY_MODEL_CAPS);
            }
            editor.putString(KEY_NAME, name);
            editor.putString(KEY_BASE, normalizedBase);
            editor.putString(KEY_MODEL, model);
            editor.putString(KEY_IMAGE_MODEL, imageModel);
            if (args.has("readTimeout")) {
                int seconds = args.optInt("readTimeout", 60);
                if (seconds < 15 || seconds > 600) throw new IllegalArgumentException("Read timeout must be 15 to 600 seconds.");
                editor.putInt(KEY_READ_TIMEOUT, seconds);
            }

            if (hasKeyField) {
                if (incomingKey == null || incomingKey.isEmpty()) {
                    editor.remove(KEY_ENC_IV);
                    editor.remove(KEY_ENC_CT);
                } else {
                    validateApiKey(incomingKey);
                    EncryptedBlob blob = encryptSecret(incomingKey);
                    editor.putString(KEY_ENC_IV, blob.ivBase64);
                    editor.putString(KEY_ENC_CT, blob.ciphertextBase64);
                }
            }

            if (!editor.commit()) {
                throw new IOException("Failed to persist provider settings.");
            }
            return buildStateLocked();
        }
    }

    // All activity instances share the same gallery. Publish a new ID only after its
    // bytes are durable; never rewrite a file referenced by the previous index.
    private static final Object PRINT_LOCK = new Object();
    private static final Pattern PRINT_ID = Pattern.compile("[A-Za-z0-9-]{1,80}");

    JSONObject addPrint(String prompt, String model, String mime, String encoded) throws IOException, JSONException {
        byte[] bytes = java.util.Base64.getDecoder().decode(encoded.replace("\r", "").replace("\n", ""));
        if (bytes.length == 0 || bytes.length > MAX_IMAGE_RESPONSE_BYTES) throw new IOException("Invalid print size.");
        String id = UUID.randomUUID().toString();
        JSONObject entry = new JSONObject().put("id", id).put("prompt", prompt).put("model", model)
                .put("mime", mime).put("at", System.currentTimeMillis());
        synchronized (PRINT_LOCK) {
            JSONArray previous = loadPrints();
            JSONArray next = new JSONArray().put(entry);
            for (int i = 0; i < previous.length() && next.length() < MAX_PRINTS; i++) next.put(previous.get(i));
            File file = printFile(id);
            if (!file.createNewFile()) throw new IOException("Could not create the print.");
            try {
                try (FileOutputStream stream = new FileOutputStream(file)) {
                    stream.write(bytes);
                    stream.getFD().sync();
                }
                if (Thread.currentThread().isInterrupted()) throw new IOException("Image generation stopped.");
                publishPrints(next);
            } catch (IOException e) {
                file.delete();
                throw e;
            }
            prunePrintFiles(next);
            return entry;
        }
    }

    boolean clearPrints() throws IOException {
        synchronized (PRINT_LOCK) {
            JSONArray empty = new JSONArray();
            publishPrints(empty);
            if (!prunePrintFiles(empty)) throw new IOException("Some files could not be removed. Retry clearing prints.");
            return true;
        }
    }

    private void publishPrints(JSONArray next) throws IOException {
        String previous = prefs.getString(KEY_PRINTS, "[]");
        SharedPreferences.Editor editor = prefs.edit().putString(KEY_PRINTS, next.toString());
        for (String key : prefs.getAll().keySet()) if (key.startsWith(PRINT_PREFIX)) editor.remove(key);
        if (!editor.commit()) {
            // SharedPreferences can change its in-memory map even if the disk write fails.
            if (!prefs.edit().putString(KEY_PRINTS, previous).commit()) {
                throw new IOException("Could not restore the print index. Check available device storage.");
            }
            throw new IOException("Could not save the print gallery.");
        }
    }

    private boolean prunePrintFiles(JSONArray index) {
        Set<String> keep = new HashSet<>();
        for (int i = 0; i < index.length(); i++) keep.add(index.optJSONObject(i).optString("id") + ".bin");
        File dir = new File(appContext.getFilesDir(), "prints");
        File[] files = dir.listFiles();
        if (files == null) return !dir.exists();
        boolean removed = true;
        for (File file : files) {
            String name = file.getName();
            if (name.endsWith(".bin") && !keep.contains(name) && !file.delete()) removed = false;
        }
        return removed;
    }

    JSONArray loadPrints() throws IOException {
        synchronized (PRINT_LOCK) {
            JSONArray index;
            try { index = new JSONArray(prefs.getString(KEY_PRINTS, "[]")); }
            catch (JSONException ignored) { return new JSONArray(); }
            JSONArray result = new JSONArray();
            for (int i = 0; i < index.length() && result.length() < MAX_PRINTS; i++) {
                JSONObject item = index.optJSONObject(i);
                if (item == null) continue;
                String id = item.optString("id", "");
                if (!PRINT_ID.matcher(id).matches() || !printFile(id).isFile()) continue;
                item.remove("base64");
                result.put(item);
            }
            return result;
        }
    }

    private JSONObject publishedPrint(String id) throws IOException {
        synchronized (PRINT_LOCK) {
            try {
                JSONArray index = loadPrints();
                for (int i = 0; i < index.length(); i++) {
                    if (index.getJSONObject(i).getString("id").equals(id)) return index.getJSONObject(i);
                }
            } catch (JSONException e) {
                throw new IOException("Cannot read the print gallery.", e);
            }
            throw new IOException("Print unavailable.");
        }
    }

    String printMime(String id) throws IOException {
        String mime = publishedPrint(id).optString("mime", "image/png");
        switch (mime) {
            case "image/jpeg": case "image/webp": case "image/gif": return mime;
            default: return "image/png";
        }
    }

    InputStream openPrint(String id) throws IOException {
        synchronized (PRINT_LOCK) {
            publishedPrint(id);
            return new FileInputStream(printFile(id));
        }
    }

    private File printFile(String id) throws IOException {
        File dir = new File(appContext.getFilesDir(), "prints");
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("Could not create the print folder.");
        return new File(dir, id + ".bin");
    }

    public JSONObject setLocation(boolean enabled) throws Exception {
        synchronized (stateLock) {
            if (!prefs.edit().putBoolean(KEY_AUTO_LOCATION, enabled).commit()) {
                throw new IOException("Failed to persist location preference.");
            }
            return buildStateLocked();
        }
    }

    public boolean autoLocation() {
        synchronized (stateLock) {
            return prefs.getBoolean(KEY_AUTO_LOCATION, true);
        }
    }

    public int readTimeoutMs() {
        return Math.max(15, Math.min(600, prefs.getInt(KEY_READ_TIMEOUT, 60))) * 1000;
    }

    /** true/false when /models metadata declares image input; null when it says nothing. */
    public Boolean supportsImages(String model) {
        try {
            JSONObject caps = new JSONObject(prefs.getString(KEY_MODEL_CAPS, "{}"));
            return caps.has(model) ? caps.getBoolean(model) : null;
        } catch (JSONException e) {
            return null;
        }
    }

    public JSONObject deleteThread(String id) throws Exception {
        String targetId = id == null ? "" : id.trim();
        synchronized (stateLock) {
            if (!targetId.isEmpty()) {
                List<ThreadRecord> threads = loadThreadsLocked();
                boolean removed = false;
                for (int i = threads.size() - 1; i >= 0; i--) {
                    if (targetId.equals(threads.get(i).id)) {
                        threads.remove(i);
                        removed = true;
                    }
                }
                if (removed) {
                    saveThreadsLocked(threads);
                }
            }
            return buildStateLocked();
        }
    }

    public JSONArray models() throws Exception {
        ProviderConfig config = readProviderConfig();
        if (config.base.isEmpty()) {
            throw new IllegalStateException("Configure an HTTPS provider base URL first.");
        }
        String endpoint = validateAndNormalizeBase(config.base) + "/models";

        RequestToken token = registerRequest();
        try {
            HttpResult res = executeHttpsRequest(
                    token,
                    "GET",
                    endpoint,
                    config.apiKey,
                    null,
                    readTimeoutMs(),
                    MAX_JSON_RESPONSE_BYTES
            );
            token.throwIfCancelled();

            String body = new String(res.body, StandardCharsets.UTF_8);
            Set<String> ids = new LinkedHashSet<>();
            JSONObject capabilities = new JSONObject();
            parseModelIds(body, ids, capabilities);
            synchronized (stateLock) {
                if (!prefs.edit().putString(KEY_MODEL_CAPS, capabilities.toString()).commit()) {
                    throw new IOException("Failed to save model capabilities.");
                }
            }

            List<String> sorted = new ArrayList<>(ids);
            Collections.sort(sorted, String.CASE_INSENSITIVE_ORDER);
            JSONArray out = new JSONArray();
            for (String modelId : sorted) {
                out.put(modelId);
            }
            return out;
        } finally {
            unregisterRequest(token);
        }
    }

    /** Opt-in end-to-end check: send a generated digits image and confirm the model reads it. */
    public JSONObject checkModel(JSONObject args) throws Exception {
        ProviderConfig config = readProviderConfig();
        if (config.base.isEmpty() || config.model.isEmpty()) {
            throw new IllegalStateException("Save a provider and chat model first.");
        }
        String digits = String.valueOf(1000 + new java.util.Random().nextInt(9000));
        String jpeg = VisionProbe.digitsBase64(digits);
        JSONArray messages = new JSONArray().put(new JSONObject()
                .put("role", "user").put("content", ChatWire.visionUserMessage(jpeg)));
        JSONObject payload = new JSONObject().put("model", config.model).put("messages", messages);
        RequestToken token = registerRequest();
        try {
            HttpResult res = executeHttpsRequest(token, "POST",
                    validateAndNormalizeBase(config.base) + "/chat/completions", config.apiKey,
                    ChatWire.encodeJson(payload).getBytes(StandardCharsets.UTF_8), readTimeoutMs(), MAX_JSON_RESPONSE_BYTES);
            token.throwIfCancelled();
            String reply = extractChatContent(new String(res.body, StandardCharsets.UTF_8));
            JSONObject out = new JSONObject();
            out.put("expected", digits);
            out.put("reply", reply);
            out.put("matched", reply.replaceAll("[^0-9]", "").equals(digits));
            return out;
        } finally {
            unregisterRequest(token);
        }
    }

    public JSONObject image(JSONObject args) throws Exception {
        if (args == null) {
            throw new IllegalArgumentException("Image request arguments are required.");
        }
        String prompt = args.optString("prompt", "").trim();
        if (prompt.isEmpty()) {
            throw new IllegalArgumentException("Enter a prompt to generate an image.");
        }
        if (prompt.length() > MAX_IMAGE_PROMPT_CHARS) {
            throw new IllegalArgumentException("Image prompt is too long.");
        }

        ProviderConfig config = readProviderConfig();
        if (config.base.isEmpty()) {
            throw new IllegalStateException("Configure an HTTPS provider base URL first.");
        }
        String requestedModel = args.optString("model", "").trim();
        String effectiveModel = !requestedModel.isEmpty() ? requestedModel : config.imageModel;
        if (effectiveModel.isEmpty()) {
            throw new IllegalStateException("Configure an image model in Providers or enter a model override.");
        }

        String endpoint = validateAndNormalizeBase(config.base) + "/images/generations";
        RequestToken token = registerRequest();
        try {
            JSONObject payload = new JSONObject();
            payload.put("model", effectiveModel);
            payload.put("prompt", prompt);
            payload.put("n", 1);
            payload.put("response_format", "b64_json");

            HttpResult res;
            try {
                res = executeHttpsRequest(
                        token,
                        "POST",
                        endpoint,
                        config.apiKey,
                        payload.toString().getBytes(StandardCharsets.UTF_8),
                        IMAGE_READ_TIMEOUT_MS,
                        MAX_IMAGE_RESPONSE_BYTES
                );
            } catch (ProviderHttpException httpEx) {
                if (httpEx.statusCode == 400
                        && httpEx.getMessage() != null
                        && httpEx.getMessage().toLowerCase(Locale.US).contains("response_format")) {
                    token.throwIfCancelled();
                    payload.remove("response_format");
                    res = executeHttpsRequest(
                            token,
                            "POST",
                            endpoint,
                            config.apiKey,
                            payload.toString().getBytes(StandardCharsets.UTF_8),
                            IMAGE_READ_TIMEOUT_MS,
                            MAX_IMAGE_RESPONSE_BYTES
                    );
                } else {
                    throw httpEx;
                }
            }

            token.throwIfCancelled();
            JSONObject json = new JSONObject(new String(res.body, StandardCharsets.UTF_8));
            JSONArray data = json.optJSONArray("data");
            if (data == null || data.length() == 0) {
                throw new IOException("Provider returned no image data.");
            }
            JSONObject first = data.optJSONObject(0);
            if (first == null) {
                throw new IOException("Provider returned an invalid image payload.");
            }
            String b64 = first.optString("b64_json", "").trim();
            if (b64.isEmpty()) {
                throw new IOException("Provider did not return base64 image data.");
            }

            String mime = detectImageMime(first, json, b64);
            token.throwIfCancelled();
            return addPrint(prompt, effectiveModel, mime, b64);
        } finally {
            unregisterRequest(token);
        }
    }

    public JSONObject send(String threadId, String text, String liveContext, ChatPhoto photo) throws Exception {
        String cleanText = text == null ? "" : text.trim();
        if (cleanText.isEmpty() && photo == null) {
            throw new IllegalArgumentException("Enter a message or attach a photo.");
        }
        if (cleanText.length() > MAX_PROMPT_CHARS) {
            throw new IllegalArgumentException("Message is too long.");
        }

        String cleanLiveContext = liveContext == null ? "" : liveContext.trim();
        if (cleanLiveContext.length() > MAX_LIVE_CONTEXT_CHARS) {
            cleanLiveContext = cleanLiveContext.substring(0, MAX_LIVE_CONTEXT_CHARS);
        }

        final ProviderConfig config;
        final String normalizedBase;
        final String requestedThreadId = threadId == null ? "" : threadId.trim();
        final boolean isNewThread;
        final String resolvedThreadId;
        final List<MessageRecord> historySnapshot = new ArrayList<>();

        synchronized (stateLock) {
            config = readProviderConfigLocked();
            if (config.base.isEmpty()) {
                throw new IllegalStateException("Configure an HTTPS provider base URL first.");
            }
            if (config.model.isEmpty()) {
                throw new IllegalStateException("Configure a chat model in Providers first.");
            }
            normalizedBase = validateAndNormalizeBase(config.base);

            if (photo != null && !photo.matches(photo.id, requestedThreadId, normalizedBase, config.model)) {
                throw new IllegalStateException("The photo destination changed. Remove and attach the photo again.");
            }
            if (requestedThreadId.isEmpty()) {
                isNewThread = true;
                resolvedThreadId = UUID.randomUUID().toString();
            } else {
                isNewThread = false;
                List<ThreadRecord> threads = loadThreadsLocked();
                ThreadRecord existing = findThread(threads, requestedThreadId);
                if (existing == null) {
                    throw new IllegalArgumentException("Conversation not found. Start a new chat.");
                }
                if (!matchesRoute(existing, normalizedBase, config.model)) {
                    String pinned = formatRouteSummary(existing.routeBase, existing.routeModel);
                    String current = formatRouteSummary(normalizedBase, config.model);
                    throw new IllegalStateException(
                            "This chat is pinned to " + pinned
                                    + ". Start a new chat to use " + current + "."
                    );
                }
                resolvedThreadId = existing.id;
                int start = Math.max(0, existing.messages.size() - MAX_CONTEXT_MESSAGES);
                for (int i = start; i < existing.messages.size(); i++) {
                    historySnapshot.add(existing.messages.get(i));
                }
            }
        }

        JSONArray messagesPayload = new JSONArray();
        if (!cleanLiveContext.isEmpty()) {
            JSONObject sysMsg = new JSONObject();
            sysMsg.put("role", "system");
            sysMsg.put("content", cleanLiveContext);
            messagesPayload.put(sysMsg);
        }
        for (MessageRecord m : historySnapshot) {
            if (m.photos != null && !m.photos.isEmpty()) {
                messagesPayload.put(ChatPhoto.userMessage(m.content, new ChatPhoto(m.photos, "", "", "")));
            } else {
                JSONObject item = new JSONObject();
                item.put("role", m.role);
                item.put("content", m.content);
                messagesPayload.put(item);
            }
        }
        messagesPayload.put(ChatPhoto.userMessage(cleanText, photo));

        JSONObject payload = new JSONObject();
        payload.put("model", config.model);
        payload.put("messages", messagesPayload);

        String endpoint = normalizedBase + "/chat/completions";
        RequestToken token = registerRequest();
        try {
            StringBuilder streamed = new StringBuilder();
            HttpResult res = executeHttpsRequest(
                    token,
                    "POST",
                    endpoint,
                    config.apiKey,
                    ChatWire.encodeJson(payload).getBytes(StandardCharsets.UTF_8),
                    readTimeoutMs(),
                    MAX_JSON_RESPONSE_BYTES,
                    "text/event-stream, application/json",
                    (line) -> {
                        String delta = parseStreamDelta(line);
                        if (delta != null && streamed.length() < MAX_STORED_MESSAGE_CHARS) streamed.append(delta);
                    }
            );
            token.throwIfCancelled();

            String assistantContent = streamed.length() > 0
                    ? streamed.toString()
                    : extractChatContent(new String(res.body, StandardCharsets.UTF_8));
            if (assistantContent.isEmpty()) {
                throw new IOException("Provider returned an empty reply.");
            }

            // Persist only if request was not cancelled and thread state is still valid.
            synchronized (stateLock) {
                token.throwIfCancelled();
                List<ThreadRecord> threads = loadThreadsLocked();
                ThreadRecord target;
                if (isNewThread) {
                    target = new ThreadRecord(
                            resolvedThreadId,
                            buildThreadTitle(cleanText.isEmpty() ? "Photo conversation" : cleanText),
                            System.currentTimeMillis(),
                            normalizedBase,
                            config.model,
                            new ArrayList<MessageRecord>()
                    );
                    threads.add(0, target);
                } else {
                    target = findThread(threads, resolvedThreadId);
                    if (target == null) {
                        throw new CancellationException("Conversation was deleted before reply completed.");
                    }
                    if (!matchesRoute(target, normalizedBase, config.model)) {
                        throw new IllegalStateException("Conversation route changed. Start a new chat.");
                    }
                    target.at = System.currentTimeMillis();
                    threads.remove(target);
                    threads.add(0, target);
                }

                // Keep the photo with its turn so follow-ups about it still reach the model.
                String saved = cleanText.isEmpty() ? "[Photo]" : cleanText;
                target.messages.add(new MessageRecord("user", clampString(saved, MAX_STORED_MESSAGE_CHARS),
                        photo == null ? null : photo.jpegBytes()));
                target.messages.add(new MessageRecord("assistant", clampString(assistantContent, MAX_STORED_MESSAGE_CHARS)));

                // Keep the newest photo turns only: drop photos from older user turns first.
                int photoTurns = 0;
                for (MessageRecord m : target.messages) if (m.photos != null && !m.photos.isEmpty()) photoTurns++;
                for (int i = 0; i < target.messages.size() && photoTurns > MAX_PHOTO_TURNS; i++) {
                    MessageRecord m = target.messages.get(i);
                    if (m.photos != null && !m.photos.isEmpty()) {
                        target.messages.set(i, new MessageRecord(m.role, m.content));
                        photoTurns--;
                    }
                }

                while (target.messages.size() > MAX_MESSAGES_PER_THREAD) {
                    target.messages.remove(0);
                }
                while (threads.size() > MAX_THREADS) {
                    threads.remove(threads.size() - 1);
                }

                saveThreadsLocked(threads);
            }

            JSONObject out = new JSONObject();
            out.put("threadId", resolvedThreadId);
            out.put("content", assistantContent);
            return out;
        } finally {
            unregisterRequest(token);
        }
    }

    public void cancel() {
        List<RequestToken> snapshot;
        synchronized (requestLock) {
            snapshot = new ArrayList<>(activeRequests);
        }
        for (RequestToken token : snapshot) {
            token.cancelAsync();
        }
    }

    /* Internal State Helpers */

    private JSONObject buildStateLocked() throws JSONException {
        JSONObject state = new JSONObject();
        state.put("name", prefs.getString(KEY_NAME, ""));
        state.put("base", prefs.getString(KEY_BASE, ""));
        state.put("model", prefs.getString(KEY_MODEL, ""));
        state.put("imageModel", prefs.getString(KEY_IMAGE_MODEL, ""));
        state.put("readTimeout", prefs.getInt(KEY_READ_TIMEOUT, 60));
        try { state.put("modelCapabilities", new JSONObject(prefs.getString(KEY_MODEL_CAPS, "{}"))); }
        catch (JSONException e) { state.put("modelCapabilities", new JSONObject()); }
        state.put("hasKey", hasStoredKeyLocked());
        state.put("autoLocation", prefs.getBoolean(KEY_AUTO_LOCATION, true));

        List<ThreadRecord> threads = loadThreadsLocked();
        JSONArray threadsArr = new JSONArray();
        for (ThreadRecord t : threads) {
            JSONObject obj = new JSONObject();
            obj.put("id", t.id);
            obj.put("title", t.title);
            obj.put("at", t.at);
            JSONArray msgs = new JSONArray();
            for (MessageRecord m : t.messages) {
                JSONObject mObj = new JSONObject();
                mObj.put("role", m.role);
                mObj.put("content", m.content);
                msgs.put(mObj);
            }
            obj.put("messages", msgs);
            threadsArr.put(obj);
        }
        state.put("threads", threadsArr);
        return state;
    }

    private boolean hasStoredKeyLocked() {
        String iv = prefs.getString(KEY_ENC_IV, "");
        String ct = prefs.getString(KEY_ENC_CT, "");
        return !iv.isEmpty() && !ct.isEmpty();
    }

    private ProviderConfig readProviderConfig() throws Exception {
        synchronized (stateLock) {
            return readProviderConfigLocked();
        }
    }

    private ProviderConfig readProviderConfigLocked() throws Exception {
        String base = prefs.getString(KEY_BASE, "").trim();
        String model = prefs.getString(KEY_MODEL, "").trim();
        String imageModel = prefs.getString(KEY_IMAGE_MODEL, "").trim();
        String apiKey = "";
        if (hasStoredKeyLocked()) {
            String iv = prefs.getString(KEY_ENC_IV, "");
            String ct = prefs.getString(KEY_ENC_CT, "");
            apiKey = decryptSecret(iv, ct);
        }
        return new ProviderConfig(base, model, imageModel, apiKey);
    }

    private List<ThreadRecord> loadThreadsLocked() {
        List<ThreadRecord> list = new ArrayList<>();
        String raw = prefs.getString(KEY_THREADS, "");
        if (raw == null || raw.isEmpty()) {
            return list;
        }
        try {
            JSONArray arr = new JSONArray(raw);
            for (int i = 0; i < arr.length() && list.size() < MAX_THREADS; i++) {
                JSONObject obj = arr.optJSONObject(i);
                if (obj == null) continue;
                String id = obj.optString("id", "").trim();
                if (id.isEmpty()) continue;
                String title = obj.optString("title", "Untitled chat").trim();
                if (title.isEmpty()) title = "Untitled chat";
                long at = obj.optLong("at", 0L);
                String routeBase = obj.optString("routeBase", "").trim();
                String routeModel = obj.optString("routeModel", "").trim();

                List<MessageRecord> msgs = new ArrayList<>();
                JSONArray msgsArr = obj.optJSONArray("messages");
                if (msgsArr != null) {
                    for (int j = 0; j < msgsArr.length(); j++) {
                        JSONObject mObj = msgsArr.optJSONObject(j);
                        if (mObj == null) continue;
                        String role = mObj.optString("role", "assistant").trim();
                        if (!"user".equals(role) && !"assistant".equals(role)) {
                            continue;
                        }
                        String content = mObj.optString("content", "");
                        List<byte[]> photos = null;
                        JSONArray photosArr = mObj.optJSONArray("photos");
                        if (photosArr != null) {
                            photos = new ArrayList<>();
                            for (int k = 0; k < photosArr.length() && photos.size() < ChatPhoto.MAX_PHOTOS; k++) {
                                try {
                                    byte[] bytes = android.util.Base64.decode(photosArr.optString(k, ""), android.util.Base64.NO_WRAP);
                                    if (bytes.length > 0 && bytes.length <= ChatPhoto.MAX_JPEG_BYTES) photos.add(bytes);
                                } catch (IllegalArgumentException ignored) { }
                            }
                            if (photos.isEmpty()) photos = null;
                        }
                        msgs.add(new MessageRecord(role, content, photos));
                    }
                }
                list.add(new ThreadRecord(id, title, at, routeBase, routeModel, msgs));
            }
        } catch (JSONException ignored) {
            return new ArrayList<>();
        }
        return list;
    }

    private void saveThreadsLocked(List<ThreadRecord> threads) throws Exception {
        JSONArray arr = new JSONArray();
        int limit = Math.min(threads.size(), MAX_THREADS);
        for (int i = 0; i < limit; i++) {
            ThreadRecord t = threads.get(i);
            JSONObject obj = new JSONObject();
            obj.put("id", t.id);
            obj.put("title", t.title);
            obj.put("at", t.at);
            obj.put("routeBase", t.routeBase);
            obj.put("routeModel", t.routeModel);
            JSONArray msgs = new JSONArray();
            for (MessageRecord m : t.messages) {
                JSONObject mObj = new JSONObject();
                mObj.put("role", m.role);
                mObj.put("content", m.content);
                if (m.photos != null && !m.photos.isEmpty()) {
                    JSONArray photos = new JSONArray();
                    for (byte[] bytes : m.photos) photos.put(android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP));
                    mObj.put("photos", photos);
                }
                msgs.put(mObj);
            }
            obj.put("messages", msgs);
            arr.put(obj);
        }
        if (!prefs.edit().putString(KEY_THREADS, arr.toString()).commit()) {
            throw new IOException("Failed to persist conversation history.");
        }
    }

    private static ThreadRecord findThread(List<ThreadRecord> threads, String id) {
        for (ThreadRecord t : threads) {
            if (id.equals(t.id)) {
                return t;
            }
        }
        return null;
    }

    private static boolean matchesRoute(ThreadRecord thread, String normalizedBase, String model) {
        if (thread.routeBase == null || thread.routeBase.isEmpty()
                || thread.routeModel == null || thread.routeModel.isEmpty()) {
            return false;
        }
        return thread.routeBase.equals(normalizedBase) && thread.routeModel.equals(model);
    }

    private static String formatRouteSummary(String base, String model) {
        String host = base;
        try {
            URI u = new URI(base);
            if (u.getHost() != null && !u.getHost().isEmpty()) {
                host = u.getHost();
            }
        } catch (Exception ignored) {
            // Fallback to raw base string.
        }
        if (model != null && !model.isEmpty()) {
            return host + " (" + model + ")";
        }
        return host;
    }

    private static String buildThreadTitle(String firstUserText) {
        String singleLine = firstUserText.replaceAll("\\s+", " ").trim();
        if (singleLine.isEmpty()) {
            return "New chat";
        }
        if (singleLine.length() <= 60) {
            return singleLine;
        }
        return singleLine.substring(0, 57).trim() + "...";
    }

    /* Validation & Crypto */

    private static String validateAndNormalizeBase(String rawBase) {
        String trimmed = rawBase == null ? "" : rawBase.trim();
        if (trimmed.isEmpty() || trimmed.length() > MAX_BASE_URL_CHARS) {
            throw new IllegalArgumentException("Provider base URL is invalid.");
        }
        for (int i = 0; i < trimmed.length(); i++) {
            char c = trimmed.charAt(i);
            if (c <= 0x1F || c == 0x7F || Character.isWhitespace(c)) {
                throw new IllegalArgumentException("Provider base URL contains invalid characters.");
            }
        }

        final URI uri;
        try {
            uri = new URI(trimmed);
        } catch (Exception e) {
            throw new IllegalArgumentException("Provider base URL is not a valid URL.");
        }

        String scheme = uri.getScheme();
        if (scheme == null || !"https".equalsIgnoreCase(scheme)) {
            throw new IllegalArgumentException("Provider base URL must use https://.");
        }
        if (uri.getRawUserInfo() != null) {
            throw new IllegalArgumentException("Provider base URL must not contain embedded credentials.");
        }
        if (uri.getRawQuery() != null) {
            throw new IllegalArgumentException("Provider base URL must not contain a query string.");
        }
        if (uri.getRawFragment() != null) {
            throw new IllegalArgumentException("Provider base URL must not contain a fragment.");
        }

        String host = uri.getHost();
        if (host == null || host.trim().isEmpty()) {
            throw new IllegalArgumentException("Provider base URL must include a valid host.");
        }
        int port = uri.getPort();
        if (port < -1 || port == 0 || port > 65535) {
            throw new IllegalArgumentException("Provider base URL has an invalid port.");
        }

        String path = uri.getRawPath();
        if (path == null) {
            path = "";
        }
        if (path.contains("/../") || path.endsWith("/..") || path.equals("..")) {
            throw new IllegalArgumentException("Provider base URL path is invalid.");
        }
        while (path.endsWith("/")) {
            path = path.substring(0, path.length() - 1);
        }

        String normalizedHost = host.toLowerCase(Locale.US);
        StringBuilder sb = new StringBuilder();
        sb.append("https://").append(normalizedHost);
        if (port != -1 && port != 443) {
            sb.append(':').append(port);
        }
        sb.append(path);

        String normalized = sb.toString();
        try {
            URL url = new URL(normalized);
            if (!"https".equalsIgnoreCase(url.getProtocol())) {
                throw new IllegalArgumentException("Provider base URL must use https://.");
            }
        } catch (IllegalArgumentException e) {
            throw e;
        } catch (Exception e) {
            throw new IllegalArgumentException("Provider base URL is not a valid HTTPS URL.");
        }
        return normalized;
    }

    private static void validateApiKey(String key) {
        if (key.length() > MAX_API_KEY_CHARS) {
            throw new IllegalArgumentException("API key is too long.");
        }
        for (int i = 0; i < key.length(); i++) {
            char c = key.charAt(i);
            if (c == 0x0D || c == 0x0A || c < 0x20 || c == 0x7F) {
                throw new IllegalArgumentException("API key contains invalid characters.");
            }
        }
    }

    private SecretKey getOrCreateSecretKey() throws Exception {
        synchronized (cryptoLock) {
            KeyStore keyStore = KeyStore.getInstance(ANDROID_KEYSTORE);
            keyStore.load(null);
            if (keyStore.containsAlias(KEYSTORE_ALIAS)) {
                KeyStore.Entry entry = keyStore.getEntry(KEYSTORE_ALIAS, null);
                if (entry instanceof KeyStore.SecretKeyEntry) {
                    SecretKey existing = ((KeyStore.SecretKeyEntry) entry).getSecretKey();
                    if (existing != null) {
                        return existing;
                    }
                }
            }
            KeyGenerator keyGenerator = KeyGenerator.getInstance(
                    KeyProperties.KEY_ALGORITHM_AES,
                    ANDROID_KEYSTORE
            );
            KeyGenParameterSpec spec = new KeyGenParameterSpec.Builder(
                    KEYSTORE_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT
            )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .setRandomizedEncryptionRequired(true)
                    .build();
            keyGenerator.init(spec);
            return keyGenerator.generateKey();
        }
    }

    private EncryptedBlob encryptSecret(String plaintext) throws Exception {
        synchronized (cryptoLock) {
            SecretKey secretKey = getOrCreateSecretKey();
            Cipher cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION);
            cipher.init(Cipher.ENCRYPT_MODE, secretKey);
            byte[] iv = cipher.getIV();
            byte[] ciphertext = cipher.doFinal(plaintext.getBytes(StandardCharsets.UTF_8));
            return new EncryptedBlob(
                    Base64.encodeToString(iv, Base64.NO_WRAP),
                    Base64.encodeToString(ciphertext, Base64.NO_WRAP)
            );
        }
    }

    private String decryptSecret(String ivBase64, String ciphertextBase64) throws Exception {
        synchronized (cryptoLock) {
            try {
                SecretKey secretKey = getOrCreateSecretKey();
                byte[] iv = Base64.decode(ivBase64, Base64.NO_WRAP);
                byte[] ciphertext = Base64.decode(ciphertextBase64, Base64.NO_WRAP);
                Cipher cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION);
                cipher.init(Cipher.DECRYPT_MODE, secretKey, new GCMParameterSpec(GCM_TAG_BITS, iv));
                byte[] plain = cipher.doFinal(ciphertext);
                return new String(plain, StandardCharsets.UTF_8);
            } catch (Exception e) {
                throw new IllegalStateException(
                        "Saved API key could not be decrypted. Re-enter your key in Providers."
                );
            }
        }
    }

    /* HTTP & Cancellation */

    private RequestToken registerRequest() {
        RequestToken token = new RequestToken(Thread.currentThread());
        synchronized (requestLock) {
            activeRequests.add(token);
        }
        return token;
    }

    private void unregisterRequest(RequestToken token) {
        synchronized (requestLock) {
            activeRequests.remove(token);
        }
        token.clearConnection();
    }

    private HttpResult executeHttpsRequest(
            RequestToken token,
            String method,
            String urlString,
            String apiKey,
            byte[] requestBody,
            int readTimeoutMs,
            int maxResponseBytes
    ) throws Exception {
        return executeHttpsRequest(token, method, urlString, apiKey, requestBody, readTimeoutMs, maxResponseBytes, "application/json", null);
    }

    interface LineSink { void line(String value) throws IOException; }

    private HttpResult executeHttpsRequest(
            RequestToken token,
            String method,
            String urlString,
            String apiKey,
            byte[] requestBody,
            int readTimeoutMs,
            int maxResponseBytes,
            String accept,
            LineSink sink
    ) throws Exception {
        token.throwIfCancelled();
        HttpsURLConnection conn = null;
        try {
            URL url = new URL(urlString);
            if (!"https".equalsIgnoreCase(url.getProtocol())) {
                throw new IllegalArgumentException("Only HTTPS provider URLs are allowed.");
            }
            HttpURLConnection rawConn = (HttpURLConnection) url.openConnection();
            if (!(rawConn instanceof HttpsURLConnection)) {
                rawConn.disconnect();
                throw new IllegalArgumentException("Only HTTPS connections are allowed.");
            }
            conn = (HttpsURLConnection) rawConn;
            token.attachConnection(conn);

            conn.setInstanceFollowRedirects(false);
            conn.setUseCaches(false);
            conn.setConnectTimeout(CONNECT_TIMEOUT_MS);
            conn.setReadTimeout(readTimeoutMs);
            conn.setRequestMethod(method);
            conn.setRequestProperty("Accept", accept);
            conn.setRequestProperty("User-Agent", "Permuse-Android/1.0");
            if (apiKey != null && !apiKey.isEmpty()) {
                conn.setRequestProperty("Authorization", "Bearer " + apiKey);
            }

            if (requestBody != null) {
                conn.setDoOutput(true);
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                conn.setFixedLengthStreamingMode(requestBody.length);
                try (OutputStream os = conn.getOutputStream()) {
                    os.write(requestBody);
                    os.flush();
                }
            }

            token.throwIfCancelled();
            int status = conn.getResponseCode();

            if (status >= 300 && status < 400) {
                throw new IOException("Provider returned a redirect (HTTP " + status + "), which is not allowed.");
            }

            if (status >= 200 && status < 300) {
                long contentLength = conn.getContentLengthLong();
                if (contentLength > maxResponseBytes) {
                    throw new IOException("Provider response exceeded size limit.");
                }
                String contentType = conn.getContentType() == null ? "" : conn.getContentType().toLowerCase(Locale.US);
                boolean streaming = sink != null && contentType.contains("text/event-stream");
                ByteArrayOutputStream raw = new ByteArrayOutputStream();
                try (InputStream in = conn.getInputStream()) {
                    if (streaming) {
                        // SSE: dispatch complete lines to the sink and keep only a bounded copy.
                        ByteArrayOutputStream line = new ByteArrayOutputStream();
                        int total = 0, b;
                        while ((b = in.read()) != -1) {
                            token.throwIfCancelled();
                            if (++total > maxResponseBytes) throw new IOException("Provider response exceeded size limit.");
                            if (raw.size() < MAX_ERROR_RESPONSE_BYTES) raw.write(b);
                            if (b == '\n') {
                                sink.line(line.toString(StandardCharsets.UTF_8.name()));
                                line.reset();
                            } else if (line.size() < 256 * 1024) {
                                line.write(b);
                            }
                        }
                        if (line.size() > 0) sink.line(line.toString(StandardCharsets.UTF_8.name()));
                        return new HttpResult(status, raw.toByteArray());
                    }
                    byte[] buffer = new byte[8192];
                    int read, total = 0;
                    while ((read = in.read(buffer)) != -1) {
                        token.throwIfCancelled();
                        total += read;
                        if (total > maxResponseBytes) throw new IOException("Provider response exceeded size limit.");
                        raw.write(buffer, 0, read);
                    }
                }
                return new HttpResult(status, raw.toByteArray());
            }

            InputStream errStream = conn.getErrorStream();
            byte[] errBytes = errStream != null
                    ? readBoundedStream(errStream, MAX_ERROR_RESPONSE_BYTES, token)
                    : new byte[0];
            String safeMessage = buildSafeHttpError(status, errBytes);
            throw new ProviderHttpException(status, safeMessage);
        } catch (ProviderHttpException | IllegalArgumentException | IllegalStateException e) {
            throw e;
        } catch (SocketTimeoutException e) {
            if (token.isCancelled()) {
                throw new CancellationException("Request cancelled.");
            }
            throw new IOException("Provider request timed out.");
        } catch (UnknownHostException e) {
            if (token.isCancelled()) {
                throw new CancellationException("Request cancelled.");
            }
            throw new IOException("Could not resolve provider host.");
        } catch (SSLException e) {
            if (token.isCancelled()) {
                throw new CancellationException("Request cancelled.");
            }
            throw new IOException("Secure TLS connection to provider failed.");
        } catch (IOException e) {
            if (token.isCancelled() || Thread.currentThread().isInterrupted()) {
                throw new CancellationException("Request cancelled.");
            }
            String msg = sanitizeErrorText(e.getMessage());
            if (msg.isEmpty()) {
                throw new IOException("Network error while contacting provider.");
            }
            throw new IOException(msg);
        } finally {
            if (conn != null) {
                try {
                    conn.disconnect();
                } catch (Throwable ignored) {
                    // Best effort cleanup.
                }
            }
        }
    }

    private static byte[] readBoundedStream(InputStream input, int maxBytes, RequestToken token) throws IOException {
        if (input == null) {
            return new byte[0];
        }
        try (InputStream in = input) {
            ByteArrayOutputStream baos = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            int total = 0;
            int read;
            while ((read = in.read(buffer)) != -1) {
                token.throwIfCancelled();
                total += read;
                if (total > maxBytes) {
                    throw new IOException("Provider response exceeded size limit.");
                }
                baos.write(buffer, 0, read);
            }
            return baos.toByteArray();
        }
    }

    private static String buildSafeHttpError(int status, byte[] errorBody) {
        String detail = "";
        if (errorBody != null && errorBody.length > 0) {
            String raw = new String(errorBody, StandardCharsets.UTF_8).trim();
            try {
                JSONObject obj = new JSONObject(raw);
                JSONObject errObj = obj.optJSONObject("error");
                if (errObj != null) {
                    detail = errObj.optString("message", "");
                } else if (obj.has("message")) {
                    detail = obj.optString("message", "");
                } else if (obj.has("detail")) {
                    detail = obj.optString("detail", "");
                }
            } catch (JSONException ignored) {
                detail = "";
            }
        }
        detail = sanitizeErrorText(detail);
        if (detail.isEmpty()) {
            if (status == 401 || status == 403) {
                return "Provider rejected authentication (HTTP " + status + ").";
            }
            if (status == 404) {
                return "Provider endpoint or model was not found (HTTP 404).";
            }
            if (status == 429) {
                return "Provider rate limit reached (HTTP 429).";
            }
            return "Provider request failed (HTTP " + status + ").";
        }
        return "Provider error (HTTP " + status + "): " + detail;
    }

    private static String sanitizeErrorText(String raw) {
        if (raw == null) return "";
        String cleaned = raw.replaceAll("[\\r\\n\\t]+", " ").trim();
        cleaned = SECRET_REDACT_PATTERN.matcher(cleaned).replaceAll("[redacted]");
        if (cleaned.length() > 240) {
            cleaned = cleaned.substring(0, 237).trim() + "...";
        }
        return cleaned;
    }

    /* Response Parsing */

    /** true/false when /models metadata declares image input; null when it says nothing. */
    private static Boolean supportsImages(JSONObject entry) {
        JSONObject architecture = entry.optJSONObject("architecture");
        JSONArray list = architecture == null ? null : architecture.optJSONArray("input_modalities");
        if (list == null) list = entry.optJSONArray("input_modalities");
        if (list != null && list.length() > 0) {
            boolean hasImage = false;
            for (int i = 0; i < list.length(); i++) {
                String value = list.optString(i, "").trim().toLowerCase(Locale.US);
                if (value.isEmpty()) return null;
                if ("image".equals(value)) hasImage = true;
            }
            return hasImage;
        }
        JSONObject caps = entry.optJSONObject("capabilities");
        if (caps != null && caps.has("vision")) return caps.optBoolean("vision", false);
        return null;
    }

    private static void parseModelIds(String body, Set<String> out, JSONObject capabilities) throws JSONException {
        String trimmed = body == null ? "" : body.trim();
        if (trimmed.isEmpty()) return;
        if (trimmed.startsWith("[")) {
            collectModelArray(new JSONArray(trimmed), out, capabilities);
            return;
        }
        JSONObject root = new JSONObject(trimmed);
        if (root.has("data") && root.optJSONArray("data") != null) {
            collectModelArray(root.getJSONArray("data"), out, capabilities);
        } else if (root.has("models") && root.optJSONArray("models") != null) {
            collectModelArray(root.getJSONArray("models"), out, capabilities);
        }
    }

    private static void collectModelArray(JSONArray arr, Set<String> out, JSONObject capabilities) {
        for (int i = 0; i < arr.length(); i++) {
            Object item = arr.opt(i);
            if (item instanceof String) {
                String s = ((String) item).trim();
                if (!s.isEmpty()) out.add(s);
            } else if (item instanceof JSONObject) {
                JSONObject obj = (JSONObject) item;
                String id = obj.optString("id", "").trim();
                if (id.isEmpty()) id = obj.optString("name", "").trim();
                if (id.isEmpty()) continue;
                out.add(id);
                Boolean images = supportsImages(obj);
                if (images != null) {
                    try { capabilities.put(id, images.booleanValue()); } catch (JSONException ignored) { }
                }
            }
        }
    }

    /** Extract one assistant text piece from an SSE data line, or null for non-text frames. */
    static String parseStreamDelta(String line) {
        return ChatWire.parseDelta(line);
    }

    private static String extractChatContent(String body) throws JSONException {
        JSONObject root = new JSONObject(body);
        JSONArray choices = root.optJSONArray("choices");
        if (choices == null || choices.length() == 0) {
            return "";
        }
        JSONObject first = choices.optJSONObject(0);
        if (first == null) {
            return "";
        }
        JSONObject message = first.optJSONObject("message");
        if (message == null) {
            return first.optString("text", "").trim();
        }
        Object contentObj = message.opt("content");
        if (contentObj instanceof String) {
            return ((String) contentObj).trim();
        }
        if (contentObj instanceof JSONArray) {
            JSONArray parts = (JSONArray) contentObj;
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < parts.length(); i++) {
                JSONObject part = parts.optJSONObject(i);
                if (part == null) continue;
                String text = part.optString("text", "");
                if (!text.isEmpty()) {
                    if (sb.length() > 0) sb.append('\n');
                    sb.append(text);
                }
            }
            return sb.toString().trim();
        }
        return "";
    }

    private static String detectImageMime(JSONObject firstItem, JSONObject root, String b64) {
        String format = firstItem.optString("mime_type", "").trim();
        if (format.isEmpty()) {
            format = root.optString("output_format", "").trim().toLowerCase(Locale.US);
        }
        if ("image/jpeg".equalsIgnoreCase(format) || "jpeg".equals(format) || "jpg".equals(format)) {
            return "image/jpeg";
        }
        if ("image/webp".equalsIgnoreCase(format) || "webp".equals(format)) {
            return "image/webp";
        }
        if ("image/gif".equalsIgnoreCase(format) || "gif".equals(format)) {
            return "image/gif";
        }
        if ("image/png".equalsIgnoreCase(format) || "png".equals(format)) {
            return "image/png";
        }

        try {
            String prefix = b64.length() > 32 ? b64.substring(0, 32) : b64;
            byte[] head = Base64.decode(prefix, Base64.DEFAULT);
            if (head.length >= 3 && (head[0] & 0xFF) == 0xFF && (head[1] & 0xFF) == 0xD8 && (head[2] & 0xFF) == 0xFF) {
                return "image/jpeg";
            }
            if (head.length >= 4 && head[0] == 'G' && head[1] == 'I' && head[2] == 'F' && head[3] == '8') {
                return "image/gif";
            }
            if (head.length >= 12
                    && head[0] == 'R' && head[1] == 'I' && head[2] == 'F' && head[3] == 'F'
                    && head[8] == 'W' && head[9] == 'E' && head[10] == 'B' && head[11] == 'P') {
                return "image/webp";
            }
        } catch (IllegalArgumentException ignored) {
            // Default to image/png if sniffing fails.
        }
        return "image/png";
    }

    private static String clampString(String s, int maxLen) {
        if (s == null) return "";
        return s.length() <= maxLen ? s : s.substring(0, maxLen);
    }

    /* Data Holders */

    private static final class ProviderConfig {
        final String base;
        final String model;
        final String imageModel;
        final String apiKey;

        ProviderConfig(String base, String model, String imageModel, String apiKey) {
            this.base = base;
            this.model = model;
            this.imageModel = imageModel;
            this.apiKey = apiKey;
        }
    }

    private static final class EncryptedBlob {
        final String ivBase64;
        final String ciphertextBase64;

        EncryptedBlob(String ivBase64, String ciphertextBase64) {
            this.ivBase64 = ivBase64;
            this.ciphertextBase64 = ciphertextBase64;
        }
    }

    private static final class HttpResult {
        final int statusCode;
        final byte[] body;

        HttpResult(int statusCode, byte[] body) {
            this.statusCode = statusCode;
            this.body = body;
        }
    }

    private static final class ProviderHttpException extends IOException {
        final int statusCode;

        ProviderHttpException(int statusCode, String message) {
            super(message);
            this.statusCode = statusCode;
        }
    }

    private static final class MessageRecord {
        final String role;
        final String content;
        /** Photo bytes kept with this turn so follow-up questions still see the image. Null for text-only turns. */
        final List<byte[]> photos;

        MessageRecord(String role, String content) {
            this(role, content, null);
        }

        MessageRecord(String role, String content, List<byte[]> photos) {
            this.role = role;
            this.content = content;
            this.photos = photos;
        }
    }

    private static final class ThreadRecord {
        final String id;
        final String title;
        long at;
        final String routeBase;
        final String routeModel;
        final List<MessageRecord> messages;

        ThreadRecord(
                String id,
                String title,
                long at,
                String routeBase,
                String routeModel,
                List<MessageRecord> messages
        ) {
            this.id = id;
            this.title = title;
            this.at = at;
            this.routeBase = routeBase;
            this.routeModel = routeModel;
            this.messages = messages;
        }
    }

    private static final class RequestToken {
        private final Thread workerThread;
        private final AtomicBoolean cancelled = new AtomicBoolean(false);
        private final Object connLock = new Object();
        private HttpURLConnection connection;

        RequestToken(Thread workerThread) {
            this.workerThread = workerThread;
        }

        boolean isCancelled() {
            return cancelled.get();
        }

        void throwIfCancelled() {
            if (cancelled.get() || Thread.currentThread().isInterrupted()) {
                throw new CancellationException("Request cancelled.");
            }
        }

        void attachConnection(HttpURLConnection conn) {
            boolean shouldDisconnect = false;
            synchronized (connLock) {
                if (cancelled.get()) {
                    shouldDisconnect = true;
                } else {
                    this.connection = conn;
                }
            }
            if (shouldDisconnect) {
                try {
                    conn.disconnect();
                } catch (Throwable ignored) {
                    // Best effort.
                }
                throw new CancellationException("Request cancelled.");
            }
        }

        void clearConnection() {
            synchronized (connLock) {
                this.connection = null;
            }
        }

        void cancelAsync() {
            cancelled.set(true);
            final HttpURLConnection toDisconnect;
            synchronized (connLock) {
                toDisconnect = this.connection;
                this.connection = null;
            }
            if (workerThread != null) {
                workerThread.interrupt();
            }
            if (toDisconnect != null) {
                Thread t = new Thread(() -> {
                    try {
                        toDisconnect.disconnect();
                    } catch (Throwable ignored) {
                        // Best effort disconnect.
                    }
                }, "permuse-cancel");
                t.setDaemon(true);
                t.start();
            }
        }
    }
}
