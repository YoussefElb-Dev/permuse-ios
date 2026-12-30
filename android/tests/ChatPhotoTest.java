package app.permuse.android;

import org.json.JSONArray;
import org.json.JSONObject;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.List;
import javax.imageio.ImageIO;

/** Host JVM regression: exercises the actual message encoders, no network or Android runtime. */
public final class ChatPhotoTest {
    public static void main(String[] args) throws Exception {
        List<byte[]> jpegs = new ArrayList<>();
        for (int i = 0; i < 2; i++) {
            ByteArrayOutputStream photo = new ByteArrayOutputStream();
            if (!ImageIO.write(new BufferedImage(64, 48, BufferedImage.TYPE_INT_RGB), "jpeg", photo)) throw new AssertionError();
            jpegs.add(photo.toByteArray());
        }
        ChatPhoto staged = new ChatPhoto(jpegs, "thread", "https://unit.invalid", "model");
        if (staged.matches(staged.id, "other", staged.base, staged.model)
                || staged.matches("old", "thread", staged.base, staged.model)
                || staged.matches(staged.id, "thread", "https://other.invalid", staged.model)
                || staged.matches(staged.id, "thread", staged.base, "another")) throw new AssertionError("route changed");
        if (!staged.matches(staged.id, "thread", staged.base, staged.model)) throw new AssertionError("route");
        if (staged.size() != 2) throw new AssertionError("count");
        for (String text : new String[]{"Describe this", ""}) {
            String rawWire = ChatWire.encodeJson(ChatPhoto.userMessage(text, staged));
            if (!rawWire.contains("data:image/jpeg;base64,") || rawWire.contains("data:image\\/jpeg"))
                throw new AssertionError("escaped data URL slash on wire");
            JSONObject user = new JSONObject(rawWire);
            JSONArray content = user.getJSONArray("content");
            int expected = 2 + (text.isEmpty() ? 0 : 1);
            if (!"user".equals(user.getString("role")) || content.length() != expected) throw new AssertionError();
            if (!text.isEmpty() && !text.equals(content.getJSONObject(0).getString("text"))) throw new AssertionError();
            for (int i = text.isEmpty() ? 0 : 1; i < content.length(); i++) {
                JSONObject part = content.getJSONObject(i);
                String url = part.getJSONObject("image_url").getString("url");
                byte[] expectedJpeg = jpegs.get(i - (text.isEmpty() ? 0 : 1));
                if (!"image_url".equals(part.getString("type")) || !url.startsWith("data:image/jpeg;base64,") ||
                    !Arrays.equals(expectedJpeg, Base64.getDecoder().decode(url.substring(url.indexOf(',') + 1)))) throw new AssertionError();
            }
        }
        if (!"Plain".equals(ChatPhoto.userMessage("Plain", null).getString("content"))) throw new AssertionError();
        String literalBackslash = ChatWire.encodeJson(new JSONObject().put("text", "a\\/b"));
        if (!"a\\/b".equals(new JSONObject(literalBackslash).getString("text"))) throw new AssertionError("backslash corrupted");

        boolean rejected = false;
        try { new ChatPhoto(new ArrayList<>(), "", "", ""); } catch (IllegalArgumentException e) { rejected = true; }
        if (!rejected) throw new AssertionError("empty photo set accepted");

        // A picker result must not be able to change the approved bytes later.
        byte[] source = {1, 2, 3};
        ChatPhoto snapshot = new ChatPhoto(Arrays.asList(source), "", "", "");
        source[0] = 0;
        snapshot.jpegBytes().get(0)[1] = 0;
        if (!Arrays.equals(snapshot.jpegBytes().get(0), new byte[]{1, 2, 3})) throw new AssertionError("mutable JPEG snapshot");

        // SSE parsing: text deltas collected, non-text frames and [DONE] ignored.
        if (!"Hel".equals(ChatWire.parseDelta("data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}"))) throw new AssertionError("delta");
        if (ChatWire.parseDelta("data: [DONE]") != null) throw new AssertionError("done");
        if (ChatWire.parseDelta("event: ping") != null) throw new AssertionError("event line");
        if (ChatWire.parseDelta("data: {\"choices\":[]}") != null) throw new AssertionError("empty choices");
        if (!"lo".equals(ChatWire.parseDelta("data: {\"choices\":[{\"message\":{\"content\":\"lo\"}}]}"))) throw new AssertionError("message fallback");

        // Vision probe: fixed prompt plus exactly one image part carrying the JPEG.
        String sample = Base64.getEncoder().encodeToString(jpegs.get(0));
        JSONArray probe = ChatWire.visionUserMessage(sample);
        if (probe.length() != 2 || !ChatWire.VISION_PROMPT.equals(probe.getJSONObject(0).getString("text"))
                || !("data:image/jpeg;base64," + sample).equals(probe.getJSONObject(1).getJSONObject("image_url").getString("url")))
            throw new AssertionError("probe");

        System.out.println("Pass: destination binding, two JPEGs, mixed, image-only, plain text, limits, SSE parsing, vision probe");
    }
}
