package messenger;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/** Length-prefixed UTF-8 fields. Limits apply before allocating input buffers. */
public final class Wire {
    public static final int MAX_FRAME = 262144;
    private Wire() {}
    public record Frame(String type, String request, List<String> fields) {
        public String field(int index) { return fields.get(index); }
        public void require(int count) throws IOException {
            if (fields.size() != count) throw new IOException("Wrong protocol field count.");
        }
    }
    public static Frame frame(String type, String request, String... fields) {
        return new Frame(type, request, List.of(fields));
    }
    public static byte[] encode(Frame frame) throws IOException {
        var bytes = new ByteArrayOutputStream();
        try (var out = new DataOutputStream(bytes)) {
            writeText(out, frame.type());
            writeText(out, frame.request());
            out.writeInt(frame.fields().size());
            for (String field : frame.fields()) writeText(out, field);
        }
        if (bytes.size() > MAX_FRAME) throw new IOException("Message exceeds protocol limit.");
        return bytes.toByteArray();
    }
    private static void writeText(DataOutputStream out, String text) throws IOException {
        byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
        out.writeInt(bytes.length);
        out.write(bytes);
    }
    public static void write(OutputStream output, Frame frame) throws IOException {
        byte[] bytes = encode(frame);
        synchronized (output) {
            var out = new DataOutputStream(output);
            out.writeInt(bytes.length);
            out.write(bytes);
            out.flush();
        }
    }
    public static Frame read(InputStream input) throws IOException {
        var in = new DataInputStream(input);
        int length = in.readInt();
        if (length < 12 || length > MAX_FRAME) throw new IOException("Invalid frame length.");
        byte[] bytes = new byte[length];
        in.readFully(bytes);
        return decode(bytes);
    }
    public static Frame decode(byte[] bytes) throws IOException {
        if (bytes.length > MAX_FRAME) throw new IOException("Frame too large.");
        var in = new DataInputStream(new ByteArrayInputStream(bytes));
        String type = readText(in);
        String request = readText(in);
        int count = in.readInt();
        if (count < 0 || count > 12) throw new IOException("Invalid field count.");
        List<String> fields = new ArrayList<>();
        for (int i = 0; i < count; i++) fields.add(readText(in));
        if (in.available() != 0) throw new IOException("Trailing protocol data.");
        return new Frame(type, request, List.copyOf(fields));
    }
    private static String readText(DataInputStream in) throws IOException {
        int length = in.readInt();
        if (length < 0 || length > in.available()) throw new IOException("Invalid text length.");
        byte[] bytes = new byte[length];
        in.readFully(bytes);
        return new String(bytes, StandardCharsets.UTF_8);
    }
}
