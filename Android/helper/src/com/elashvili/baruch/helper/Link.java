package com.elashvili.baruch.helper;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * How the app and the helper talk, over a socket that only this phone can reach. Any app could connect to it, or take the
 * helper's port once it has ended, so each side first proves that it knows the secret, which itself is never sent.
 */
public final class Link {
    /** Answers with the helper's build, a long. */
    public static final int PING = 1;
    /** Followed by the name of a `Side.Kind`. From then on the helper sends sound until the socket closes. */
    public static final int LISTEN = 2;
    public static final int QUIT = 3;
    /** Answers with the package of the app that has the call, or with nothing. */
    public static final int WHO = 4;

    private Link() {}

    public static boolean greet(DataInputStream in, DataOutputStream out, byte[] secret, boolean isHelper) throws IOException {
        byte[] mine = new byte[32], theirs = new byte[32], proof = new byte[32];
        new SecureRandom().nextBytes(mine);
        out.write(mine);
        out.flush();
        in.readFully(theirs);
        // The app proves itself first, so the helper says nothing to a stranger.
        if (!isHelper) { out.write(prove(secret, "app", mine, theirs)); out.flush(); }
        in.readFully(proof);
        if (!MessageDigest.isEqual(proof, prove(secret, isHelper ? "app" : "helper", theirs, mine))) return false;
        if (isHelper) { out.write(prove(secret, "helper", mine, theirs)); out.flush(); }
        return true;
    }

    private static byte[] prove(byte[] secret, String who, byte[] own, byte[] other) throws IOException {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(secret, "HmacSHA256"));
            mac.update(who.getBytes());
            mac.update(own);
            return mac.doFinal(other);
        } catch (GeneralSecurityException e) { throw new IOException(e); }
    }
}
