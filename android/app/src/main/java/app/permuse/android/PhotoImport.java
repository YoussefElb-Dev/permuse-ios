package app.permuse.android;

import android.content.ContentResolver;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Matrix;
import android.media.ExifInterface;
import android.net.Uri;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;

/** Read user-selected content URIs once, on the worker. No path or library access. */
final class PhotoImport {
    private static final int MAX_INPUT_BYTES = 32 * 1024 * 1024;
    private static final int MAX_BUDGET_BYTES = 4 * 1_000_000;
    private static final int MAX_SIDE = 2048;

    final ChatPhoto photo;
    final String preview;

    PhotoImport(ContentResolver resolver, List<Uri> uris, String thread, String base, String model) throws IOException {
        if (uris == null || uris.isEmpty() || uris.size() > ChatPhoto.MAX_PHOTOS) throw new IOException("Select one to four photos.");
        List<byte[]> encoded = new ArrayList<>();
        List<String> previews = new ArrayList<>();
        // Split the request budget so four photos still fit.
        int perPhoto = MAX_BUDGET_BYTES / uris.size();
        for (Uri uri : uris) {
            if (uri == null || !"content".equals(uri.getScheme())) throw new IOException("Select photos from Files.");
            Bitmap upright = upright(resolver, uri);
            try {
                encoded.add(encode(upright, perPhoto));
                previews.add(thumbnail(upright));
            } finally {
                upright.recycle();
            }
        }
        photo = new ChatPhoto(encoded, thread, base, model);
        preview = previews.get(0);
    }

    private static Bitmap upright(ContentResolver resolver, Uri uri) throws IOException {
        ByteArrayOutputStream input = new ByteArrayOutputStream();
        try (InputStream stream = resolver.openInputStream(uri)) {
            if (stream == null) throw new IOException("Cannot open this photo.");
            byte[] buffer = new byte[32768];
            int count;
            while ((count = stream.read(buffer)) != -1) {
                if (Thread.currentThread().isInterrupted()) throw new IOException("Import stopped.");
                if (input.size() + count > MAX_INPUT_BYTES) throw new IOException("Choose a photo under 32 MB.");
                input.write(buffer, 0, count);
            }
        }
        byte[] bytes = input.toByteArray();
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
        int w = options.outWidth, h = options.outHeight;
        if (w < 1 || h < 1 || w > 16384 || h > 16384 || (long) w * h > 50_000_000L) {
            throw new IOException("Choose a supported still photo up to 50 megapixels.");
        }
        options.inJustDecodeBounds = false;
        options.inSampleSize = 1;
        while (Math.max(w, h) > MAX_SIDE * options.inSampleSize) options.inSampleSize *= 2;
        Bitmap image = BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
        if (image == null) throw new IOException("Photo could not be decoded. Animated images and some HEIC files are not supported.");
        Matrix orientation = new Matrix();
        try {
            ExifInterface exif = new ExifInterface(new ByteArrayInputStream(bytes));
            switch (exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                case ExifInterface.ORIENTATION_FLIP_HORIZONTAL: orientation.setScale(-1, 1); break;
                case ExifInterface.ORIENTATION_FLIP_VERTICAL: orientation.setScale(1, -1); break;
                case ExifInterface.ORIENTATION_ROTATE_90: orientation.setRotate(90); break;
                case ExifInterface.ORIENTATION_ROTATE_180: orientation.setRotate(180); break;
                case ExifInterface.ORIENTATION_ROTATE_270: orientation.setRotate(270); break;
                case ExifInterface.ORIENTATION_TRANSPOSE: orientation.setRotate(90); orientation.postScale(-1, 1); break;
                case ExifInterface.ORIENTATION_TRANSVERSE: orientation.setRotate(270); orientation.postScale(-1, 1); break;
            }
        } catch (IOException ignored) { /* Some supported formats have no EXIF reader. */ }
        Bitmap rotated = Bitmap.createBitmap(image, 0, 0, image.getWidth(), image.getHeight(), orientation, true);
        if (rotated != image) image.recycle();
        if (!rotated.hasAlpha()) return rotated;
        Bitmap opaque = Bitmap.createBitmap(rotated.getWidth(), rotated.getHeight(), Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(opaque);
        canvas.drawColor(Color.WHITE);
        canvas.drawBitmap(rotated, 0, 0, null);
        rotated.recycle();
        return opaque;
    }

    /** Shrink dimensions and quality until this photo fits its share of the request budget. */
    private static byte[] encode(Bitmap source, int budget) throws IOException {
        int longest = Math.max(source.getWidth(), source.getHeight());
        for (int side : new int[]{MAX_SIDE, 1536, 1024, 768, 512, 384}) {
            int target = Math.min(longest, side);
            Bitmap scaled = target == longest ? source : Bitmap.createScaledBitmap(source,
                    Math.max(1, Math.round(source.getWidth() * target / (float) longest)),
                    Math.max(1, Math.round(source.getHeight() * target / (float) longest)), true);
            try {
                ByteArrayOutputStream jpeg = new ByteArrayOutputStream();
                for (int quality : new int[]{85, 70, 55, 40, 28}) {
                    jpeg.reset();
                    if (!scaled.compress(Bitmap.CompressFormat.JPEG, quality, jpeg)) throw new IOException("Could not prepare this photo.");
                    if (jpeg.size() <= budget) return jpeg.toByteArray();
                }
            } finally {
                if (scaled != source) scaled.recycle();
            }
        }
        throw new IOException("This photo is too detailed to fit in 1 MB. Try a smaller image.");
    }

    private static String thumbnail(Bitmap upright) throws IOException {
        float scale = Math.min(1f, 160f / Math.max(upright.getWidth(), upright.getHeight()));
        Bitmap small = Bitmap.createScaledBitmap(upright, Math.max(1, Math.round(upright.getWidth() * scale)),
                Math.max(1, Math.round(upright.getHeight() * scale)), true);
        ByteArrayOutputStream jpeg = new ByteArrayOutputStream();
        try {
            if (!small.compress(Bitmap.CompressFormat.JPEG, 75, jpeg)) throw new IOException("Could not preview this photo.");
        } finally {
            if (small != upright) small.recycle();
        }
        return "data:image/jpeg;base64," + Base64.getEncoder().encodeToString(jpeg.toByteArray());
    }
}
