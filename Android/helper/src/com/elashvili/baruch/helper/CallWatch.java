package com.elashvili.baruch.helper;

import android.media.AudioManager;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/** Tells the app when a call begins and ends, so that the app itself needn't run in between. Hears nothing. */
final class CallWatch {
    private static final String APP = "com.elashvili.baruch";
    /** Some apps switch to call sound for a moment, for a voice message or a ringtone. */
    private static final int SETTLED = 2;

    private final ScheduledExecutorService thread = Executors.newSingleThreadScheduledExecutor();
    private boolean isOn;

    void start() throws ReflectiveOperationException {
        AudioManager audio = ShellContext.get().getSystemService(AudioManager.class);
        audio.addOnModeChangedListener(thread, mode -> thread.schedule(() -> look(audio), SETTLED, TimeUnit.SECONDS));
    }

    private void look(AudioManager audio) {
        int mode = audio.getMode();
        boolean now = mode == AudioManager.MODE_IN_CALL || mode == AudioManager.MODE_IN_COMMUNICATION;
        if (now == isOn) return;
        isOn = now;
        try {
            ProcessBuilder pb = new ProcessBuilder("am", "broadcast", "--include-stopped-packages", "-n", APP + "/.CallNews", "--ez", "isOn", "" + now, "--es", "app", now ? caller() : "-")
                .redirectErrorStream(true).redirectOutput(new java.io.File("/dev/null"));
            pb.environment().remove("BARUCH_SECRET");
            pb.start();
        } catch (Exception e) { System.err.println("Telling the app failed: " + e); }
    }

    /** The package of the app that has the call, or "". Android tells it only in this report. */
    static String caller() {
        try {
            ProcessBuilder pb = new ProcessBuilder("dumpsys", "audio").redirectErrorStream(true);
            pb.environment().remove("BARUCH_SECRET");
            Process report = pb.start();
            String found = "";
            try (BufferedReader lines = new BufferedReader(new InputStreamReader(report.getInputStream()))) {
                boolean isOwner = false;
                for (String line; (line = lines.readLine()) != null; ) {
                    if (line.startsWith("- Mode owner:")) isOwner = true;
                    else if (line.startsWith("- Mode owner stack")) break;
                    else if (isOwner && line.trim().startsWith("- Package:")) { found = line.substring(line.indexOf(':') + 1).trim(); break; }
                }
            }
            report.destroy();
            return found;
        } catch (Exception e) { return ""; }
    }
}
