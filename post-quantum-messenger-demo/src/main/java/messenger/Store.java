package messenger;

import java.nio.file.*;
import java.sql.*;
import java.util.*;

/** One synchronized JDBC connection. Transactions serialize duplicate checking and inserts. */
public final class Store implements AutoCloseable {
    private final Connection db;
    public Store(Path path) throws Exception {
        Files.createDirectories(path.toAbsolutePath().getParent());
        db = DriverManager.getConnection("jdbc:sqlite:" + path.toAbsolutePath());
        try (Statement s = db.createStatement()) {
            s.execute("PRAGMA foreign_keys=ON");
            s.execute("PRAGMA busy_timeout=5000");
            s.execute("PRAGMA journal_mode=WAL");
            s.execute("CREATE TABLE IF NOT EXISTS users (name TEXT PRIMARY KEY, public_key TEXT NOT NULL)");
            s.execute("CREATE TABLE IF NOT EXISTS messages (id TEXT PRIMARY KEY, sender TEXT NOT NULL REFERENCES users(name), recipient TEXT NOT NULL REFERENCES users(name), payload BLOB NOT NULL, delivered INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)");
        }
    }
    public synchronized String key(String name) throws SQLException {
        try (var s = db.prepareStatement("SELECT public_key FROM users WHERE name=?")) {
            s.setString(1, name);
            try (var rows = s.executeQuery()) { return rows.next() ? rows.getString(1) : null; }
        }
    }
    public synchronized void register(String name, String publicKey) throws SQLException {
        try (var s = db.prepareStatement("INSERT INTO users(name,public_key) VALUES(?,?)")) {
            s.setString(1, name); s.setString(2, publicKey); s.executeUpdate();
        }
    }
    public synchronized List<String> users() throws SQLException {
        List<String> names = new ArrayList<>();
        try (var s = db.createStatement(); var rows = s.executeQuery("SELECT name FROM users ORDER BY name")) {
            while (rows.next()) names.add(rows.getString(1));
        }
        return names;
    }
    public synchronized boolean save(Wire.Frame message) throws Exception {
        byte[] payload = Wire.encode(message);
        db.setAutoCommit(false);
        try {
            try (var s = db.prepareStatement("SELECT payload FROM messages WHERE id=?")) {
                s.setString(1, message.field(0));
                try (var rows = s.executeQuery()) {
                    if (rows.next()) {
                        if (!Arrays.equals(payload, rows.getBytes(1))) throw new SQLException("Message ID conflict.");
                        db.commit();
                        return false;
                    }
                }
            }
            try (var s = db.prepareStatement("INSERT INTO messages(id,sender,recipient,payload) VALUES(?,?,?,?)")) {
                s.setString(1, message.field(0)); s.setString(2, message.field(1));
                s.setString(3, message.field(2)); s.setBytes(4, payload); s.executeUpdate();
            }
            db.commit();
            return true;
        } catch (Exception e) { db.rollback(); throw e; }
        finally { db.setAutoCommit(true); }
    }
    public synchronized List<Wire.Frame> pending(String name) throws Exception {
        List<Wire.Frame> result = new ArrayList<>();
        try (var s = db.prepareStatement("SELECT payload FROM messages WHERE recipient=? AND delivered=0 ORDER BY rowid")) {
            s.setString(1, name);
            try (var rows = s.executeQuery()) {
                while (rows.next()) result.add(Wire.decode(rows.getBytes(1)));
            }
        }
        return result;
    }
    public synchronized void acknowledge(String name, String id) throws SQLException {
        try (var s = db.prepareStatement("UPDATE messages SET delivered=1 WHERE id=? AND recipient=?")) {
            s.setString(1, id); s.setString(2, name); s.executeUpdate();
        }
    }
    @Override public synchronized void close() throws SQLException { db.close(); }
}
