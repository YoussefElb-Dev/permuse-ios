package app.permuse.android;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import java.io.ByteArrayOutputStream;
import java.util.Base64;

/**
 * An opt-in end-to-end check. The expected digits occur only in the JPEG,
 * never in the prompt. A successful HTTP response alone proves nothing.
 */
final class VisionProbe {
    private VisionProbe() { }

    static String digitsBase64(String digits) {
        Bitmap image = Bitmap.createBitmap(480, 200, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(image);
        canvas.drawColor(Color.WHITE);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(Color.BLACK);
        paint.setTypeface(Typeface.MONOSPACE);
        paint.setTextSize(132);
        paint.setFakeBoldText(true);
        canvas.drawText(digits, 70, 150, paint);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        if (!image.compress(Bitmap.CompressFormat.JPEG, 90, out)) throw new IllegalStateException("Could not create the vision test image.");
        image.recycle();
        return Base64.getEncoder().encodeToString(out.toByteArray());
    }
}
