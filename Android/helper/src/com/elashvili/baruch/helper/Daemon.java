package com.elashvili.baruch.helper;

import android.os.Looper;

import java.io.BufferedOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.HexFormat;

/**
 * Baruch's helper. The app starts it through adb, and it stays until the phone restarts. It holds nothing open and hears
 * nothing until the app asks. Usage: BARUCH_SECRET=hex Daemon PORT BUILD
 */
public final class Daemon {
    public static void main(String[] args) throws Exception {
        Looper.prepareMainLooper();
        byte[] secret = HexFormat.of().parseHex(System.getenv("BARUCH_SECRET"));
        if (secret.length != 32) throw new IllegalArgumentException("secret");
        long build = Long.parseLong(args[1]);
        ShellContext.get();
        ServerSocket server = new ServerSocket(Integer.parseInt(args[0]), 8, InetAddress.getByName("127.0.0.1"));
        Thread accepting = new Thread(() -> {
            while (true) {
                try {
                    Socket socket = server.accept();
                    new Thread(() -> serve(socket, secret, build)).start();
                } catch (IOException e) { System.exit(1); }
            }
        });
        accepting.start();
        new CallWatch().start();
        Looper.loop();  // Some of Android's audio classes report on the main thread.
    }

    private static void serve(Socket socket, byte[] secret, long build) {
        try (socket) {
            socket.setSoTimeout(5_000);
            socket.setTcpNoDelay(true);
            DataInputStream in = new DataInputStream(socket.getInputStream());
            DataOutputStream out = new DataOutputStream(new BufferedOutputStream(socket.getOutputStream(), 1 << 14));
            if (!Link.greet(in, out, secret, true)) return;
            switch (in.readUnsignedByte()) {
                case Link.PING: out.writeLong(build); out.flush(); break;
                case Link.LISTEN: listen(Side.Kind.valueOf(in.readUTF()), socket, out); break;
                case Link.WHO: out.writeUTF(CallWatch.caller()); out.flush(); break;
                case Link.QUIT: System.exit(0);
                default:
            }
        } catch (Exception e) { System.err.println("Connection ended: " + e); }
    }

    /** Each piece: which side (0 is the user), the source's name, how many samples, the samples. Ends when the app hangs up. */
    private static void listen(Side.Kind kind, Socket socket, DataOutputStream out) throws Exception {
        Side[] sides = kind == Side.Kind.ROOM ? new Side[] {Side.me(kind)} : new Side[] {Side.me(kind), Side.them(kind)};
        try {
            for (Side side : sides) side.start();
            while (true) {
                for (int i = 0; i < sides.length; i++) {
                    short[] block = sides[i].read();
                    out.writeByte(i);
                    out.writeUTF(sides[i].sourceName());
                    out.writeInt(block.length);
                    for (short sample : block) out.writeShort(sample);
                }
                out.flush();  // Also how a closed app is noticed.
                Thread.sleep(40);
            }
        } finally { for (Side side : sides) side.close(); }
    }
}
