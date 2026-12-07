package messenger;

import java.io.*;
import java.nio.file.*;
import java.security.*;
import java.security.spec.*;
import javax.crypto.*;
import javax.crypto.spec.*;
import java.util.Arrays;

/** Password-encrypted PKCS8 private key, written atomically per local identity. */
public final class Identity {
    private Identity() {}
    public static KeyPair loadOrCreate(Path file, char[] password) throws Exception {
        if (password.length < 8) throw new IllegalArgumentException("Use a password of at least 8 characters.");
        if (Files.exists(file)) return load(file, password);
        KeyPair pair = Crypto.generate();
        byte[] salt = Crypto.random(16);
        byte[] nonce = Crypto.random(12);
        byte[] key = passwordKey(password, salt);
        byte[] encrypted;
        try {
            var cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(key, "AES"), new GCMParameterSpec(128, nonce));
            encrypted = cipher.doFinal(pair.getPrivate().getEncoded());
        } finally { Arrays.fill(key, (byte) 0); }
        Wire.Frame record = Wire.frame("IDENTITY1", "", Crypto.base64(pair.getPublic().getEncoded()),
                Crypto.base64(salt), Crypto.base64(nonce), Crypto.base64(encrypted));
        Files.createDirectories(file.toAbsolutePath().getParent());
        Path temporary = Files.createTempFile(file.toAbsolutePath().getParent(), "identity-", ".tmp");
        try {
            try (OutputStream out = Files.newOutputStream(temporary)) { Wire.write(out, record); }
            // No overwrite: an existing identity must never be replaced by another client.
            Files.move(temporary, file);
        } finally { Files.deleteIfExists(temporary); }
        return pair;
    }
    private static KeyPair load(Path file, char[] password) throws Exception {
        Wire.Frame record;
        try (InputStream in = Files.newInputStream(file)) {
            record = Wire.read(in);
            if (in.read() != -1) throw new IOException("Invalid identity file.");
        }
        record.require(4);
        if (!record.type().equals("IDENTITY1")) throw new IOException("Unknown identity format.");
        byte[] key = passwordKey(password, Crypto.bytes(record.field(1)));
        try {
            var cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(key, "AES"),
                    new GCMParameterSpec(128, Crypto.bytes(record.field(2))));
            PrivateKey privateKey = KeyFactory.getInstance(Crypto.ALGORITHM)
                    .generatePrivate(new PKCS8EncodedKeySpec(cipher.doFinal(Crypto.bytes(record.field(3)))));
            return new KeyPair(Crypto.publicKey(record.field(0)), privateKey);
        } finally { Arrays.fill(key, (byte) 0); }
    }
    private static byte[] passwordKey(char[] password, byte[] salt) throws GeneralSecurityException {
        var spec = new PBEKeySpec(password, salt, 210000, 256);
        try { return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded(); }
        finally { spec.clearPassword(); }
    }
}
