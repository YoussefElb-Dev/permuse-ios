package app.permuse.android;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** Pure request/response shapes shared by the store and the host JVM tests. No Android APIs. */
final class ChatWire {
    static final String VISION_PROMPT = "Read the four digits in this image. Reply with just those four digits.";

    private ChatWire() { }

    /** Extract one assistant text piece from an SSE data line, or null for non-text frames. */
    static String parseDelta(String line) {
        if (line == null) return null;
        String trimmed = line.trim();
        if (!trimmed.startsWith("data:")) return null;
        String value = trimmed.substring(5).trim();
        if (value.isEmpty() || "[DONE]".equals(value)) return null;
        try {
            JSONObject root = new JSONObject(value);
            JSONArray choices = root.optJSONArray("choices");
            if (choices == null || choices.length() == 0) return null;
            JSONObject choice = choices.optJSONObject(0);
            if (choice == null) return null;
            JSONObject delta = choice.optJSONObject("delta");
            String text = delta == null ? "" : delta.optString("content", "");
            if (text.isEmpty()) {
                JSONObject message = choice.optJSONObject("message");
                text = message == null ? "" : message.optString("content", "");
            }
            return text.isEmpty() ? null : text;
        } catch (JSONException e) {
            return null;
        }
    }

    /** The exact user message: fixed prompt plus one image part. */
    static JSONArray visionUserMessage(String jpegBase64) throws JSONException {
        return new JSONArray()
                .put(new JSONObject().put("type", "text").put("text", VISION_PROMPT))
                .put(new JSONObject().put("type", "image_url").put("image_url",
                        new JSONObject().put("url", "data:image/jpeg;base64," + jpegBase64)));
    }

    /** Serialize JSON without escaping forward slashes so data URLs stay unescaped on the wire. */
    static String encodeJson(JSONObject value) {
        String raw = value.toString();
        StringBuilder out = new StringBuilder(raw.length());
        for (int i = 0; i < raw.length(); i++) {
            char c = raw.charAt(i);
            if (c == '\\' && i + 1 < raw.length()) {
                char next = raw.charAt(i + 1);
                if (next == '/') {
                    out.append('/');
                } else {
                    out.append(c).append(next);
                }
                i++;
            } else {
                out.append(c);
            }
        }
        return out.toString();
    }
}
