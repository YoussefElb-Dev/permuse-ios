package app.permuse.android;

import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.UUID;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** Only the native host holds the prepared JPEGs. The WebView selects them by ID. */
final class ChatPhoto {
    static final int MAX_PHOTOS = 4;
    static final int MAX_JPEG_BYTES = 1_000_000;
    final String id = UUID.randomUUID().toString();
    final String thread, base, model;
    private final List<byte[]> jpegs;

    ChatPhoto(List<byte[]> jpegs, String thread, String base, String model) {
        if (jpegs == null || jpegs.isEmpty() || jpegs.size() > MAX_PHOTOS) throw new IllegalArgumentException("Attach one to four photos.");
        this.jpegs = snapshot(jpegs);
        this.thread = thread;
        this.base = base;
        this.model = model;
    }

    boolean matches(String photoId, String threadId, String destination, String modelId) {
        return id.equals(photoId) && thread.equals(threadId) && base.equals(destination) && model.equals(modelId);
    }

    int size() { return jpegs.size(); }

    private static List<byte[]> snapshot(List<byte[]> images) {
        List<byte[]> copy = new ArrayList<>(images.size());
        for (byte[] jpeg : images) {
            if (jpeg == null || jpeg.length == 0 || jpeg.length > MAX_JPEG_BYTES) {
                throw new IllegalArgumentException("Photo must fit in 1 MB.");
            }
            copy.add(jpeg.clone());
        }
        return copy;
    }

    List<byte[]> jpegBytes() { return snapshot(jpegs); }

    /** A stable identity for history: the route plus the exact photo bytes. */
    String signature() {
        StringBuilder sb = new StringBuilder(base).append('\n').append(model);
        for (byte[] jpeg : jpegs) sb.append('\n').append(jpeg.length).append(':').append(java.util.Arrays.hashCode(jpeg));
        return sb.toString();
    }

    static JSONObject userMessage(String text, ChatPhoto photo) throws JSONException {
        JSONObject user = new JSONObject().put("role", "user");
        if (photo == null) return user.put("content", text);
        JSONArray parts = new JSONArray();
        if (!text.isEmpty()) parts.put(new JSONObject().put("type", "text").put("text", text));
        for (byte[] jpeg : photo.jpegs) {
            String url = "data:image/jpeg;base64," + Base64.getEncoder().encodeToString(jpeg);
            parts.put(new JSONObject().put("type", "image_url").put("image_url", new JSONObject().put("url", url)));
        }
        return user.put("content", parts);
    }
}
