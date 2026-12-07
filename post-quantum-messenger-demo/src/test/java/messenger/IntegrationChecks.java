package messenger;

import java.io.*;
import java.net.Socket;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;

/** End-to-end regression checks using real TCP sockets and a real SQLite database. */
public final class IntegrationChecks {
    private static void check(boolean value,String message) {
        if (!value) throw new AssertionError(message);
    }
    @FunctionalInterface interface Operation { void run() throws Exception; }
    private static void rejects(Operation action,String label) throws Exception {
        try { action.run(); }
        catch (Exception expected) { System.out.println("PASS rejection: "+label); return; }
        throw new AssertionError("Expected rejection: "+label);
    }
    private static String receive(BlockingQueue<String> queue) throws Exception {
        String value=queue.poll(10,TimeUnit.SECONDS);
        check(value!=null,"Timed out waiting for message.");
        return value;
    }
    private static Thread serve(ServerMain server) {
        Thread thread=new Thread(()->{
            try { server.serve(); } catch(Exception e) { throw new RuntimeException(e); }
        });
        thread.setDaemon(true); thread.start(); return thread;
    }
    public static void main(String[] args) throws Exception {
        byte[] ikm=new byte[22]; Arrays.fill(ikm,(byte)0x0b);
        var hex=HexFormat.of();
        byte[] prk=Hkdf.extract(hex.parseHex("000102030405060708090a0b0c"),ikm);
        check(hex.formatHex(prk).equals("077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5"),"HKDF extract");
        check(hex.formatHex(Hkdf.expand(prk,hex.parseHex("f0f1f2f3f4f5f6f7f8f9"),42))
                .equals("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"),"HKDF expand");
        System.out.println("PASS RFC 5869 test case 1.");
        var fragment=Wire.frame("TEST","id","hello","你好");
        var encoded=new ByteArrayOutputStream();
        Wire.write(encoded,fragment);
        InputStream fragmented=new FilterInputStream(new ByteArrayInputStream(encoded.toByteArray())) {
            @Override public int read(byte[] b,int off,int len) throws IOException { return super.read(b,off,Math.min(1,len)); }
        };
        check(Wire.read(fragmented).equals(fragment),"Fragmented TCP frame");
        rejects(()->Wire.read(new ByteArrayInputStream(new byte[]{127,127,127,127})),"oversized frame");
        rejects(()->Wire.read(new ByteArrayInputStream(Arrays.copyOf(encoded.toByteArray(),9))),"truncated frame");
        System.out.println("PASS protocol fragmentation.");
        Path root=Files.createTempDirectory("messenger-integration-");
        System.out.println("Test artifacts: "+root);
        char[] password="test-password-9433".toCharArray();
        var aliceKey=Identity.loadOrCreate(root.resolve("alice/identity.pqm"),password);
        var bobKey=Identity.loadOrCreate(root.resolve("bob/identity.pqm"),password);
        check(Arrays.equals(aliceKey.getPrivate().getEncoded(),
                Identity.loadOrCreate(root.resolve("alice/identity.pqm"),password).getPrivate().getEncoded()),"Identity round trip");
        rejects(()->Identity.loadOrCreate(root.resolve("alice/identity.pqm"),"wrong-password".toCharArray()),"wrong local password");
        var aliceInbox=new LinkedBlockingQueue<String>();
        var bobInbox=new LinkedBlockingQueue<String>();
        var statuses=new LinkedBlockingQueue<String>();
        Path database=root.resolve("messages.db");
        ServerMain server=new ServerMain("127.0.0.1",0,database);
        serve(server);
        int port=server.port();
        ClientConnection alice=null,bob=null;
        try {
            alice=new ClientConnection("localhost",port,"Alice",true,aliceKey,root.resolve("alice"),
                    (from,text)->aliceInbox.add(text),statuses::add);
            bob=new ClientConnection("localhost",port,"Bob",true,bobKey,root.resolve("bob"),
                    (from,text)->bobInbox.add(text),statuses::add);
            check(alice.users().equals(List.of("Alice","Bob")),"Contact list");
            rejects(()->new ClientConnection("localhost",port,"Alice",true,aliceKey,root.resolve("dup"),
                    (from,text)->{},s->{}),"duplicate registration");
            rejects(()->new ClientConnection("localhost",port,"Alice",false,bobKey,root.resolve("bad"),
                    (from,text)->{},s->{}),"wrong login key");
            alice.send("Bob","你好，Bob! 🔐",false);
            check(receive(bobInbox).equals("你好，Bob! 🔐"),"Online Unicode message");
            bob.send("Alice","Reply",false);
            check(receive(aliceInbox).equals("Reply"),"Reply");
            System.out.println("PASS online bidirectional encrypted delivery.");
            final ClientConnection a=alice,b=bob;
            ExecutorService senders=Executors.newFixedThreadPool(2);
            try {
                Future<?> first=senders.submit(()->{
                    try { for(int i=0;i<15;i++) a.send("Bob","A"+i,false); }
                    catch(Exception e) { throw new RuntimeException(e); }
                });
                Future<?> second=senders.submit(()->{
                    try { for(int i=0;i<15;i++) b.send("Alice","B"+i,false); }
                    catch(Exception e) { throw new RuntimeException(e); }
                });
                first.get(30,TimeUnit.SECONDS); second.get(30,TimeUnit.SECONDS);
                Set<String> receivedA=new HashSet<>(),receivedB=new HashSet<>();
                for(int i=0;i<15;i++) { receivedA.add(receive(aliceInbox)); receivedB.add(receive(bobInbox)); }
                check(receivedA.size()==15&&receivedB.size()==15,"Concurrent unique deliveries");
            } finally { senders.shutdownNow(); }
            System.out.println("PASS 30 simultaneous bidirectional messages.");
            statuses.clear();
            alice.send("Bob","must not display",true);
            boolean rejected=false;
            for(int i=0;i<10;i++) {
                String status=statuses.poll(1,TimeUnit.SECONDS);
                if(status!=null&&status.startsWith("Authentication failed")) { rejected=true; break; }
            }
            check(rejected&&bobInbox.isEmpty(),"Tampered plaintext rejected");
            bob.users(); // ACK has been written by the receiver before this request is answered.
            bob.close(); bob=null;
            Thread.sleep(100);
            alice.send("Bob","Offline message survives server restart",false);
            alice.close(); alice=null;
            server.close();
            server=new ServerMain("127.0.0.1",0,database);
            serve(server);
            bob=new ClientConnection("localhost",server.port(),"Bob",false,bobKey,root.resolve("bob"),
                    (from,text)->bobInbox.add(text),statuses::add);
            boolean offline=false;
            boolean sentHistory=false;
            boolean receivedHistory=false;
            for(int i=0;i<100;i++) {
                String text=receive(bobInbox);
                if(text.equals("Reply [saved]")) sentHistory=true;
                if(text.equals("你好，Bob! 🔐 [saved]")) receivedHistory=true;
                if(text.equals("Offline message survives server restart")) { offline=true; break; }
            }
            check(offline,"Offline replay");
            check(sentHistory && receivedHistory,"Sent and received history restored after reconnect.");
            System.out.println("PASS sent and received encrypted history restoration.");
            bob.users();
            try (var stored = new Store(database)) {
                check(stored.pending("Bob").isEmpty(),"Acknowledged delivery");
            }
            System.out.println("PASS offline delivery across server restart and persistent identity.");
            try(var db=java.sql.DriverManager.getConnection("jdbc:sqlite:"+database);
                    var query=db.createStatement(); var rows=query.executeQuery("SELECT count(*) FROM messages")) {
                check(rows.next()&&rows.getInt(1)==34,"Database message count");
            }
            System.out.println("ALL CHECKS PASSED");
        } finally {
            if(alice!=null) alice.close();
            if(bob!=null) bob.close();
            server.close();
            Arrays.fill(password,'\0');
        }
    }
}
