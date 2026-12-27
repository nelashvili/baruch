package com.elashvili.baruch.helper;

import java.util.ArrayList;
import java.util.List;

/**
 * One side of a call. Which source hears it depends on the app and on Android, and one that doesn't gives silence, not an
 * error. So at first all likely sources are open, best first, and the best one with sound is used. Once it is clear which one
 * works, the others are closed: with five open, the phone was seen to lose a fifth of the sound.
 */
public final class Side {
    /** ROOM is only the microphone, for people in one room. */
    public enum Kind { PHONE, INTERNET, ROOM }

    /** Seconds with sound before a source is trusted, and seconds of pure zeros before that trust ends. */
    private static final double ENOUGH = 1, LOST = 20;

    private static final class Candidate {
        final String name;
        final Source source;
        short[] block = new short[0];
        int count;
        double sound;  // seconds
        Candidate(String name) { this.name = name; source = Source.of(name); }
    }

    final String name;
    private final String[] names;
    private List<Candidate> open = new ArrayList<>();
    private Candidate last;
    private long lastSound = System.nanoTime();

    private Side(String name, String... names) { this.name = name; this.names = names; }

    /** `mic-comm` is silenced by Android while another app has a call, so it only helps on phone calls. */
    static Side me(Kind kind) {
        return switch (kind) {
            case PHONE -> new Side("me", "uplink", "mic-comm");
            case INTERNET -> new Side("me", "mic", "uplink");
            case ROOM -> new Side("me", "mic");
        };
    }

    /** On an internet call, `downlink` holds what the app plays as a call. `playback` also has media, such as music, so it comes last. */
    static Side them(Kind kind) {
        return kind == Kind.PHONE ? new Side("them", "downlink", "playback-call") : new Side("them", "playback-call", "downlink", "playback");
    }

    void start() {
        close();
        for (String each : names) {
            Candidate candidate = new Candidate(each);
            try {
                candidate.source.open();
                candidate.source.start();
                open.add(candidate);
            } catch (Exception e) {
                candidate.source.close();
                System.err.println(name + ": " + each + " didn't open: " + (e.getCause() != null ? e.getCause() : e));
            }
        }
        if (open.isEmpty()) throw new IllegalStateException("Nothing opens for " + name);
        last = open.get(0);
        lastSound = System.nanoTime();
    }

    String sourceName() { return last.name + (open.size() > 1 ? "?" : ""); }

    /** Reads what arrived since the last time, at most a tenth of a second of it. Call it at least ten times a second. */
    short[] read() {
        Candidate best = null;
        for (Candidate each : open) {
            short[] into = new short[Source.RATE / 10];
            each.count = each.source.read(into);
            each.block = into;
            if (each.count < 0) { start(); return new short[0]; }  // Android took it away
            if (!hasSound(into, each.count)) continue;
            each.sound += each.count / (double) Source.RATE;
            if (best == null) best = each;
        }
        long now = System.nanoTime();
        if (best != null) {
            last = best;
            lastSound = now;
            if (open.size() > 1 && best.sound >= ENOUGH) keep(best);
        } else if (open.size() == 1 && names.length > 1 && (now - lastSound) / 1e9 > LOST) {
            start();  // The call may have moved to where another source hears it.
            return new short[0];
        }
        return java.util.Arrays.copyOf(last.block, Math.max(last.count, 0));
    }

    private void keep(Candidate kept) {
        for (Candidate each : open) if (each != kept) each.source.close();
        open = new ArrayList<>(List.of(kept));
    }

    /** A source that doesn't hear anything gives exact zeros, or now and then a stray bit. */
    private static boolean hasSound(short[] samples, int count) {
        long sum = 0;
        for (int i = 0; i < count; i++) sum += Math.abs(samples[i]);
        return count > 0 && sum > count;
    }

    void close() {
        for (Candidate each : open) each.source.close();
        open = new ArrayList<>();
    }
}
