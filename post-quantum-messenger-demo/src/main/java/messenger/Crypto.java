package messenger;

import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.*;

public final class Crypto {
    public static final String ALGORITHM = "ML-KEM-768";
    private Crypto() {}
    public static String base64(byte[] bytes) { return Base64.getEncoder().encodeToString(bytes); }
    public static byte[] bytes(String value) { return Base64.getDecoder().decode(value); }
    public static byte[] random(int length) {
        byte[] result = new byte[length];
        new SecureRandom().nextBytes(result);
        return result;
    }
    public static KeyPair generate() throws GeneralSecurityException {
        return KeyPairGenerator.getInstance(ALGORITHM, "SunJCE").generateKeyPair();
    }
    public static PublicKey publicKey(String encoded) throws GeneralSecurityException {
        PublicKey key = KeyFactory.getInstance(ALGORITHM, "SunJCE")
                .generatePublic(new X509EncodedKeySpec(bytes(encoded)));
        // Reject another ML-KEM parameter set.
        if (KEM.getInstance(ALGORITHM, "SunJCE").newEncapsulator(key).encapsulationSize() != 1088)
            throw new InvalidKeyException("ML-KEM-768 public key required.");
        return key;
    }
    public static String fingerprint(PublicKey key) throws GeneralSecurityException {
        return HexFormat.ofDelimiter(":").formatHex(MessageDigest.getInstance("SHA-256").digest(key.getEncoded()));
    }
    public static byte[] context(String sender, String recipient, String id) {
        return ("PQM1\n" + sender + "\n" + recipient + "\n" + id).getBytes(StandardCharsets.UTF_8);
    }
    public static Wire.Frame encrypt(String sender, String recipient, PublicKey publicKey,
                                     String text, boolean tamper) throws GeneralSecurityException {
        if (text.getBytes(StandardCharsets.UTF_8).length > 65536)
            throw new IllegalArgumentException("Message limit is 64 KiB.");
        var kem = KEM.getInstance(ALGORITHM, "SunJCE").newEncapsulator(publicKey).encapsulate();
        String id = UUID.randomUUID().toString();
        byte[] salt = random(32);
        byte[] nonce = random(12);
        byte[] context = context(sender, recipient, id);
        byte[] key = Hkdf.derive(kem.key().getEncoded(), salt, context);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(key, "AES"), new GCMParameterSpec(128, nonce));
        cipher.updateAAD(context);
        byte[] ciphertext = cipher.doFinal(text.getBytes(StandardCharsets.UTF_8));
        Arrays.fill(key, (byte) 0);
        if (tamper) ciphertext[0] ^= 1;
        return Wire.frame("MESSAGE", "", id, sender, recipient, base64(kem.encapsulation()),
                base64(salt), base64(nonce), base64(ciphertext));
    }
    public static String decrypt(KeyPair pair, Wire.Frame message) throws Exception {
        message.require(7);
        byte[] context = context(message.field(1), message.field(2), message.field(0));
        var secret = KEM.getInstance(ALGORITHM, "SunJCE").newDecapsulator(pair.getPrivate())
                .decapsulate(bytes(message.field(3)));
        byte[] key = Hkdf.derive(secret.getEncoded(), bytes(message.field(4)), context);
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(key, "AES"),
                    new GCMParameterSpec(128, bytes(message.field(5))));
            cipher.updateAAD(context);
            return new String(cipher.doFinal(bytes(message.field(6))), StandardCharsets.UTF_8);
        } finally { Arrays.fill(key, (byte) 0); }
    }
}
