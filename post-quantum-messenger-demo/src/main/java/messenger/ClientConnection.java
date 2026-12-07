package messenger;

import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.security.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.*;
import javax.crypto.KEM;

/** One socket reader, correlated request futures, serialized writes, durable encrypted inbox. */
public final class ClientConnection implements AutoCloseable {
    private final Socket socket;
    private final InputStream in;
    private final OutputStream out;
    private final String user;
    private final KeyPair keys;
    private final Path inbox;
    private final Path outbox;
    private final Path pinsFile;
    private final Map<String, CompletableFuture<Wire.Frame>> requests = new ConcurrentHashMap<>();
    private final Set<String> seen = new HashSet<>();
    private final BiConsumer<String,String> onMessage;
    private final Consumer<String> onStatus;
    private final Properties pins = new Properties();
    private volatile boolean closed;

    public ClientConnection(String host, int port, String user, boolean register, KeyPair keys,
            Path profile, BiConsumer<String,String> onMessage, Consumer<String> onStatus) throws Exception {
        ServerMain.validateName(user);
        this.user=user; this.keys=keys; this.onMessage=onMessage; this.onStatus=onStatus;
        Files.createDirectories(profile);
        inbox=profile.resolve("inbox.pqm");
        outbox=profile.resolve("outbox.pqm");
        pinsFile=profile.resolve("contacts.properties");
        if (Files.exists(pinsFile)) try (InputStream stream=Files.newInputStream(pinsFile)) { pins.load(stream); }
        socket=new Socket();
        try {
            socket.connect(new InetSocketAddress(host,port),5000);
            socket.setSoTimeout(15000);
            in=socket.getInputStream(); out=socket.getOutputStream();
            Wire.write(out,Wire.frame("HELLO","",user,register?"REGISTER":"LOGIN",
                    Crypto.base64(keys.getPublic().getEncoded())));
            Wire.Frame challenge=Wire.read(in);
            if (challenge.type().equals("ERROR")) throw new IOException(challenge.field(0));
            challenge.require(2);
            if (!challenge.type().equals("CHALLENGE")) throw new IOException("Expected identity challenge.");
            var secret=KEM.getInstance(Crypto.ALGORITHM, "SunJCE").newDecapsulator(keys.getPrivate())
                    .decapsulate(Crypto.bytes(challenge.field(0)));
            Wire.write(out,Wire.frame("PROOF","",Crypto.base64(Hkdf.hmac(secret.getEncoded(),
                    Crypto.bytes(challenge.field(1))))));
            Wire.Frame ready=Wire.read(in);
            if (!ready.type().equals("READY")) throw new IOException(ready.fields().isEmpty()?"Login failed.":ready.field(0));
            socket.setSoTimeout(0);
            loadHistory();
            loadSavedMessages(outbox, false);
            Thread receiver=new Thread(this::receive,"receiver-"+user);
            receiver.setDaemon(true);
            receiver.start();
        } catch (Exception e) { socket.close(); throw e; }
    }
    public List<String> users() throws Exception { return request("LIST").fields(); }
    public boolean isClosed() { return closed; }
    public synchronized String send(String recipient,String text,boolean tamper) throws Exception {
        ServerMain.validateName(recipient);
        String encoded=request("KEY",recipient).field(0);
        PublicKey publicKey=Crypto.publicKey(encoded);
        String fingerprint=Crypto.fingerprint(publicKey);
        String previous=pins.getProperty(recipient);
        if (previous!=null && !previous.equals(fingerprint))
            throw new GeneralSecurityException("Recipient key changed. Verify the fingerprint before proceeding.");
        if (previous==null) {
            pins.setProperty(recipient,fingerprint);
            try (OutputStream file=Files.newOutputStream(pinsFile)) { pins.store(file,"First-use recipient key fingerprints"); }
        }
        onStatus.accept(recipient+" fingerprint: "+fingerprint);
        Wire.Frame message=Crypto.encrypt(user,recipient,publicKey,text,tamper);
        String id=UUID.randomUUID().toString();
        var pending=new CompletableFuture<Wire.Frame>();
        requests.put(id,pending);
        try {
            Wire.write(out,new Wire.Frame("SEND",id,message.fields()));
            response(pending);
            try {
                Wire.Frame localCopy=Crypto.encrypt("You → "+recipient,user,keys.getPublic(),
                        text+(tamper?" [tampered demo]":""),false);
                appendEncrypted(outbox,localCopy);
            } catch (Exception e) {
                onStatus.accept("Message sent, but local history could not be saved: "+e.getMessage());
            }
        } finally { requests.remove(id); }
        return message.field(0);
    }
    private Wire.Frame request(String type,String... fields) throws Exception {
        if (closed) throw new IOException("Disconnected.");
        String id=UUID.randomUUID().toString();
        var pending=new CompletableFuture<Wire.Frame>();
        requests.put(id,pending);
        try {
            Wire.write(out,Wire.frame(type,id,fields));
            return response(pending);
        } finally { requests.remove(id); }
    }
    private Wire.Frame response(CompletableFuture<Wire.Frame> pending) throws Exception {
        Wire.Frame response=pending.get(15,TimeUnit.SECONDS);
        if (response.type().equals("ERROR")) throw new IOException(response.field(0));
        return response;
    }
    private void loadHistory() throws Exception {
        loadSavedMessages(inbox,true);
    }
    private void loadSavedMessages(Path path, boolean received) throws Exception {
        if (!Files.exists(path)) return;
        try (var stream=new PushbackInputStream(Files.newInputStream(path))) {
            int first;
            while ((first=stream.read())!=-1) {
                stream.unread(first);
                Wire.Frame message=Wire.read(stream);
                String plaintext=Crypto.decrypt(keys,message);
                if (!received || seen.add(message.field(0)))
                    onMessage.accept(message.field(1),plaintext+" [saved]");
            }
        }
    }
    private void receive() {
        try {
            while (!closed) {
                Wire.Frame frame=Wire.read(in);
                if (frame.type().equals("MESSAGE")) acceptMessage(frame);
                else {
                    CompletableFuture<Wire.Frame> pending=requests.get(frame.request());
                    if (pending!=null) pending.complete(frame);
                }
            }
        } catch (Exception e) {
            if (!closed) onStatus.accept("Connection closed: "+e.getMessage());
        } finally {
            closed=true;
            try { socket.close(); } catch (IOException ignored) { }
            for (var pending:requests.values()) pending.completeExceptionally(new IOException("Disconnected."));
        }
    }
    private void acceptMessage(Wire.Frame frame) throws Exception {
        frame.require(7);
        if (!frame.field(2).equals(user)) throw new IOException("Wrong message recipient.");
        if (!seen.contains(frame.field(0))) {
            String plaintext;
            try { plaintext=Crypto.decrypt(keys,frame); }
            catch (GeneralSecurityException | IllegalArgumentException e) {
                onStatus.accept("Authentication failed for a message from "+frame.field(1)+".");
                Wire.write(out,Wire.frame("ACK","",frame.field(0)));
                return;
            }
            appendEncrypted(inbox,frame);
            seen.add(frame.field(0));
            onMessage.accept(frame.field(1),plaintext);
        }
        Wire.write(out,Wire.frame("ACK","",frame.field(0)));
    }
    private static void appendEncrypted(Path path, Wire.Frame frame) throws IOException {
            byte[] encoded=Wire.encode(frame);
            // Force encrypted history to disk before acknowledging received messages.
            try (var channel=java.nio.channels.FileChannel.open(path,StandardOpenOption.CREATE,
                    StandardOpenOption.WRITE,StandardOpenOption.APPEND)) {
                var buffer=java.nio.ByteBuffer.allocate(encoded.length+4);
                buffer.putInt(encoded.length).put(encoded).flip();
                while (buffer.hasRemaining()) channel.write(buffer);
                channel.force(true);
            }
    }
    @Override public void close() throws IOException { closed=true; socket.close(); }
}
