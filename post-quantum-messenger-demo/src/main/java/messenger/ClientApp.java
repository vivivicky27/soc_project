package messenger;

import java.awt.*;
import java.awt.event.*;
import java.nio.file.*;
import java.util.Arrays;
import javax.swing.*;

public final class ClientApp {
    private final JFrame window=new JFrame("Post-Quantum Messenger");
    private final JTextField host=new JTextField("localhost",12);
    private final JTextField port=new JTextField("5000",5);
    private final JTextField username=new JTextField(10);
    private final JPasswordField password=new JPasswordField(10);
    private final JComboBox<String> mode=new JComboBox<>(new String[]{"Register","Login"});
    private final JComboBox<String> recipient=new JComboBox<>();
    private final JTextArea conversation=new JTextArea(16,65);
    private final JTextArea message=new JTextArea(3,50);
    private final JLabel status=new JLabel("Start the server, then register or log in.");
    private final JLabel fingerprint=new JLabel("Your public-key fingerprint appears after connecting.");
    private final JButton connect=new JButton("Connect");
    private final JButton disconnect=new JButton("Disconnect");
    private final JButton refresh=new JButton("Refresh Contacts");
    private final JButton send=new JButton("Send");
    private final JButton tamper=new JButton("Send Tampered Copy");
    private ClientConnection client;
    private boolean busy;
    private Timer stateTimer;

    public static void main(String[] args) {
        SwingUtilities.invokeLater(()->new ClientApp().show(args.length>0?args[0]:""));
    }
    private void show(String initialUser) {
        username.setText(initialUser);
        recipient.setEditable(true);
        conversation.setEditable(false);
        conversation.setLineWrap(true); conversation.setWrapStyleWord(true);
        message.setLineWrap(true); message.setWrapStyleWord(true);
        JPanel login=new JPanel(new FlowLayout(FlowLayout.LEFT));
        login.add(new JLabel("Host")); login.add(host);
        login.add(new JLabel("Port")); login.add(port);
        login.add(new JLabel("User")); login.add(username);
        login.add(new JLabel("Password")); login.add(password);
        login.add(mode); login.add(connect); login.add(disconnect);
        JPanel contacts=new JPanel(new FlowLayout(FlowLayout.LEFT));
        contacts.add(new JLabel("Recipient")); contacts.add(recipient); contacts.add(refresh);
        JPanel top=new JPanel(new GridLayout(0,1));
        top.add(login); top.add(fingerprint); top.add(contacts);
        JPanel actions=new JPanel(new FlowLayout(FlowLayout.RIGHT));
        actions.add(send); actions.add(tamper);
        JPanel bottom=new JPanel(new BorderLayout(5,5));
        bottom.add(new JScrollPane(message),BorderLayout.CENTER);
        bottom.add(actions,BorderLayout.EAST);
        bottom.add(status,BorderLayout.SOUTH);
        JPanel content=new JPanel(new BorderLayout(8,8));
        content.setBorder(BorderFactory.createEmptyBorder(12,12,12,12));
        content.add(top,BorderLayout.NORTH);
        content.add(new JScrollPane(conversation),BorderLayout.CENTER);
        content.add(bottom,BorderLayout.SOUTH);
        window.setContentPane(content);
        stateTimer=new Timer(500,e->updateControls());
        stateTimer.start();
        connect.addActionListener(e->connect());
        disconnect.addActionListener(e->disconnect());
        refresh.addActionListener(e->refresh());
        send.addActionListener(e->send(false));
        tamper.addActionListener(e->send(true));
        window.addWindowListener(new WindowAdapter() {
            @Override public void windowClosing(WindowEvent e) {
                disconnect();
                stateTimer.stop();
                window.dispose();
            }
        });
        window.setDefaultCloseOperation(JFrame.DO_NOTHING_ON_CLOSE);
        updateControls();
        window.pack(); window.setLocationByPlatform(true); window.setVisible(true);
    }
    private void append(String text) {
        SwingUtilities.invokeLater(()->{
            conversation.append(text+"\n"); conversation.setCaretPosition(conversation.getDocument().getLength());
        });
    }
    private void report(String text) {
        SwingUtilities.invokeLater(()->{
            status.setText(text);
            if (text.startsWith("Authentication failed")) {
                conversation.append("[Security] "+text+" Message rejected.\n");
                conversation.setCaretPosition(conversation.getDocument().getLength());
            }
        });
    }
    private void updateControls() {
        if (client!=null && client.isClosed()) client=null;
        boolean connected=client!=null;
        connect.setEnabled(!connected&&!busy);
        disconnect.setEnabled(connected&&!busy);
        refresh.setEnabled(connected&&!busy);
        send.setEnabled(connected&&!busy); tamper.setEnabled(connected&&!busy);
        username.setEnabled(!connected&&!busy); password.setEnabled(!connected&&!busy);
        host.setEnabled(!connected&&!busy); port.setEnabled(!connected&&!busy); mode.setEnabled(!connected&&!busy);
    }
    @FunctionalInterface private interface Task { void run() throws Exception; }
    private void background(Task task,Runnable success) {
        busy=true; updateControls();
        new SwingWorker<Void,Void>() {
            @Override protected Void doInBackground() throws Exception { task.run(); return null; }
            @Override protected void done() {
                busy=false;
                try { get(); success.run(); }
                catch (Exception e) {
                    Throwable cause=e.getCause()==null?e:e.getCause();
                    status.setText("Failed: "+cause.getMessage());
                }
                updateControls();
            }
        }.execute();
    }
    private void connect() {
        String user=username.getText().trim();
        String address=host.getText().trim();
        int number;
        try { ServerMain.validateName(user); number=Integer.parseInt(port.getText()); }
        catch (Exception e) { report("Enter a valid username and port."); return; }
        char[] secret=password.getPassword();
        boolean register=mode.getSelectedIndex()==0;
        conversation.setText("");
        background(()->{
            try {
                Path profile=Path.of("data","clients",user);
                var pair=Identity.loadOrCreate(profile.resolve("identity.pqm"),secret);
                ClientConnection connected=new ClientConnection(address,number,user,register,pair,profile,
                        (sender,text)->append(sender+": "+text),this::report);
                client=connected;
                SwingUtilities.invokeLater(()->fingerprint.setText("Your fingerprint: "+safeFingerprint(pair)));
            } finally { Arrays.fill(secret,'\0'); }
        },()->{ password.setText(""); status.setText("Connected as "+user); refresh(); });
    }
    private String safeFingerprint(java.security.KeyPair pair) {
        try { return Crypto.fingerprint(pair.getPublic()); }
        catch (Exception e) { return "Unavailable"; }
    }
    private void refresh() {
        ClientConnection active=client;
        if (active==null) return;
        background(()->{
            var users=active.users();
            SwingUtilities.invokeLater(()->{
                Object selected=recipient.getSelectedItem();
                recipient.removeAllItems();
                for (String user:users) if (!user.equals(username.getText().trim())) recipient.addItem(user);
                if (selected!=null) recipient.setSelectedItem(selected);
            });
        },()->status.setText("Contacts refreshed."));
    }
    private void send(boolean damaged) {
        ClientConnection active=client;
        String to=String.valueOf(recipient.getSelectedItem()).trim();
        String text=message.getText();
        if (active==null || text.isBlank() || to.equals("null")) { report("Choose a recipient and enter a message."); return; }
        background(()->active.send(to,text,damaged),()->{
            append("You → "+to+": "+text+(damaged?" [tampered demo]":""));
            message.setText(""); status.setText("Encrypted message stored by server.");
        });
    }
    private void disconnect() {
        if (client!=null) {
            try { client.close(); } catch (Exception ignored) { }
            client=null;
        }
        status.setText("Disconnected. Choose Login to reconnect with the same password.");
        mode.setSelectedIndex(1);
        updateControls();
    }
}
