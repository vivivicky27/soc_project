package messenger;

import java.security.GeneralSecurityException;
import java.util.Arrays;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/** RFC 5869 HKDF-SHA-256. Extract and Expand are implemented here. */
public final class Hkdf {
    private Hkdf() {}
    public static byte[] hmac(byte[] key, byte[] data) throws GeneralSecurityException {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(key, "HmacSHA256"));
        return mac.doFinal(data);
    }
    public static byte[] extract(byte[] salt, byte[] input) throws GeneralSecurityException {
        return hmac(salt.length == 0 ? new byte[32] : salt, input);
    }
    public static byte[] expand(byte[] prk, byte[] info, int length) throws GeneralSecurityException {
        if (length < 0 || length > 255 * 32) throw new IllegalArgumentException("Invalid HKDF length.");
        byte[] output = new byte[length];
        byte[] previous = new byte[0];
        int offset = 0;
        for (int counter = 1; offset < length; counter++) {
            byte[] blockInput = new byte[previous.length + info.length + 1];
            System.arraycopy(previous, 0, blockInput, 0, previous.length);
            System.arraycopy(info, 0, blockInput, previous.length, info.length);
            blockInput[blockInput.length - 1] = (byte) counter;
            previous = hmac(prk, blockInput);
            int count = Math.min(previous.length, length - offset);
            System.arraycopy(previous, 0, output, offset, count);
            offset += count;
        }
        Arrays.fill(previous, (byte) 0);
        return output;
    }
    public static byte[] derive(byte[] secret, byte[] salt, byte[] info) throws GeneralSecurityException {
        byte[] prk = extract(salt, secret);
        try { return expand(prk, info, 32); }
        finally { Arrays.fill(prk, (byte) 0); }
    }
}
