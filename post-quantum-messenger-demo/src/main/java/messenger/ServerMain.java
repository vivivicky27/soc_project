package messenger;

import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;
import javax.crypto.KEM;

/** TCP relay: authenticated connection identity, JDBC persistence, bounded concurrency. */
public final class ServerMain implements AutoCloseable {
    private final Store store;
    private final ServerSocket listener;
    private final ExecutorService workers = new ThreadPoolExecutor(32,32,0,TimeUnit.SECONDS,
            new SynchronousQueue<>(), new ThreadPoolExecutor.AbortPolicy());
    private final Set<Socket> sockets = ConcurrentHashMap.newKeySet();
    private final Map<String, Socket> online = new HashMap<>();
    private final Object routing = new Object();
    private volatile boolean closed;

    public ServerMain(String host, int port, Path database) throws Exception {
        store = new Store(database);
        listener = new ServerSocket();
        listener.bind(new InetSocketAddress(host, port));
    }
    public int port() { return listener.getLocalPort(); }
    public void serve() throws IOException {
        while (!closed) {
            try {
                Socket socket = listener.accept();
                socket.setSoTimeout(15000);
                sockets.add(socket);
                try { workers.execute(() -> handle(socket)); }
                catch (RejectedExecutionException e) { sockets.remove(socket); socket.close(); }
            } catch (SocketException e) { if (!closed) throw e; }
        }
    }
    private void handle(Socket socket) {
        String name = null;
        try {
            InputStream in = socket.getInputStream();
            OutputStream out = socket.getOutputStream();
            Wire.Frame hello = Wire.read(in);
            hello.require(3);
            if (!hello.type().equals("HELLO")) throw new IOException("Expected HELLO.");
            name = hello.field(0);
            validateName(name);
            String mode = hello.field(1);
            String suppliedKey = hello.field(2);
            String registeredKey = store.key(name);
            if (mode.equals("REGISTER")) {
                if (registeredKey != null) throw new IOException("Username already registered. Choose Login.");
            } else if (mode.equals("LOGIN")) {
                if (registeredKey == null || !registeredKey.equals(suppliedKey))
                    throw new IOException("Unknown identity or key mismatch.");
            } else throw new IOException("Unknown login mode.");
            var encapsulated = KEM.getInstance(Crypto.ALGORITHM, "SunJCE")
                    .newEncapsulator(Crypto.publicKey(suppliedKey)).encapsulate();
            byte[] challenge = Crypto.random(32);
            Wire.write(out, Wire.frame("CHALLENGE", "", Crypto.base64(encapsulated.encapsulation()),
                    Crypto.base64(challenge)));
            Wire.Frame proof = Wire.read(in);
            proof.require(1);
            byte[] expected = Hkdf.hmac(encapsulated.key().getEncoded(), challenge);
            if (!proof.type().equals("PROOF") || !MessageDigest.isEqual(expected, Crypto.bytes(proof.field(0))))
                throw new IOException("Identity verification failed.");
            synchronized (routing) {
                if (online.containsKey(name)) throw new IOException("Identity already connected.");
                if (mode.equals("REGISTER")) store.register(name, suppliedKey);
                online.put(name, socket);
                Wire.write(out, Wire.frame("READY", ""));
                for (Wire.Frame pending : store.pending(name)) Wire.write(out, pending);
            }
            socket.setSoTimeout(0);
            while (!closed) {
                Wire.Frame command = Wire.read(in);
                try { dispatch(name, out, command); }
                catch (Exception e) { Wire.write(out, Wire.frame("ERROR", command.request(), safeMessage(e))); }
            }
        } catch (EOFException | SocketException ignored) {
            // Peer disconnected. Pending messages remain available for reconnection.
        } catch (Exception e) {
            try { Wire.write(socket.getOutputStream(), Wire.frame("ERROR", "", safeMessage(e))); }
            catch (Exception ignored) { }
        } finally {
            synchronized (routing) { if (name != null) online.remove(name, socket); }
            sockets.remove(socket);
            try { socket.close(); } catch (IOException ignored) { }
        }
    }
    private static String safeMessage(Exception e) {
        return e.getMessage() == null ? "Request failed." : e.getMessage();
    }
    public static void validateName(String name) {
        if (!name.matches("[A-Za-z0-9_-]{1,32}")) throw new IllegalArgumentException("Username: 1-32 letters, digits, _ or -.");
    }
    private void dispatch(String name, OutputStream out, Wire.Frame command) throws Exception {
        switch (command.type()) {
            case "LIST" -> {
                command.require(0);
                Wire.write(out, new Wire.Frame("OK",command.request(),store.users()));
            }
            case "KEY" -> {
                command.require(1);
                String key = store.key(command.field(0));
                if (key == null) throw new IOException("Recipient not registered.");
                Wire.write(out, Wire.frame("OK",command.request(),key));
            }
            case "SEND" -> {
                command.require(7);
                if (!command.field(1).equals(name)) throw new IOException("Invalid sender.");
                validateName(command.field(2));
                UUID.fromString(command.field(0));
                if (Crypto.bytes(command.field(3)).length != 1088
                        || Crypto.bytes(command.field(4)).length != 32
                        || Crypto.bytes(command.field(5)).length != 12
                        || Crypto.bytes(command.field(6)).length < 16
                        || Crypto.bytes(command.field(6)).length > 65552)
                    throw new IOException("Invalid encrypted package.");
                Wire.Frame message = new Wire.Frame("MESSAGE","",command.fields());
                synchronized (routing) {
                    boolean inserted = store.save(message);
                    Socket target = online.get(command.field(2));
                    if (inserted && target != null) {
                        try { Wire.write(target.getOutputStream(),message); }
                        catch (IOException e) { target.close(); online.remove(command.field(2),target); }
                    }
                }
                Wire.write(out, Wire.frame("OK",command.request(),command.field(0)));
            }
            case "ACK" -> {
                command.require(1);
                store.acknowledge(name,command.field(0));
            }
            default -> throw new IOException("Unsupported message type.");
        }
    }
    @Override public void close() throws Exception {
        closed = true;
        listener.close();
        for (Socket socket : sockets) socket.close();
        workers.shutdownNow();
        workers.awaitTermination(5,TimeUnit.SECONDS);
        store.close();
    }
    public static void main(String[] args) throws Exception {
        int port = args.length > 0 ? Integer.parseInt(args[0]) : 5000;
        String bindAddress = args.length > 1 ? args[1] : "127.0.0.1";
        var server = new ServerMain(bindAddress, port, Path.of("data/server/messages.db"));
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            try { server.close(); } catch (Exception ignored) { }
        }));
        System.out.println("Relay listening on " + server.listener.getInetAddress().getHostAddress()
                + ":" + server.port());
        server.serve();
    }
}
