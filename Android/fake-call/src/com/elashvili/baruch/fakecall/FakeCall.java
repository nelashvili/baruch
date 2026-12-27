package com.elashvili.baruch.fakecall;

import android.app.Activity;
import android.media.*;
import android.os.Bundle;
import android.util.Log;
import android.widget.TextView;

/**
 * Behaves like an app in an internet call, to test what Baruch hears without a second person: it takes the microphone the way
 * call apps do, keeps nothing of it, and plays a quiet tone as the other side, or build/talk.wav (48 kHz mono) if it was built in. Extras: seconds, private (forbids capture), media (plays as
 * media instead of as a call).
 */
public final class FakeCall extends Activity {
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        TextView text = new TextView(this);
        text.setText("Baruch is testing. This closes by itself.");
        text.setPadding(80, 300, 80, 80);
        setContentView(text);
        int seconds = getIntent().getIntExtra("seconds", 14);
        boolean isPrivate = getIntent().getBooleanExtra("private", false), media = getIntent().getBooleanExtra("media", false);
        new Thread(() -> { try { call(seconds, isPrivate, media); } catch (Exception e) { Log.e("FakeCall", "failed", e); } finally { finishAndRemoveTask(); } }).start();
    }

    private void call(int seconds, boolean isPrivate, boolean media) throws Exception {
        AudioManager audio = getSystemService(AudioManager.class);
        audio.setMode(AudioManager.MODE_IN_COMMUNICATION);
        int rate = 48_000;
        AudioRecord microphone = new AudioRecord.Builder().setAudioSource(MediaRecorder.AudioSource.VOICE_COMMUNICATION)
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setChannelMask(AudioFormat.CHANNEL_IN_MONO).build()).build();
        microphone.startRecording();
        AudioTrack speaker = new AudioTrack.Builder()
                .setAudioAttributes(new AudioAttributes.Builder()
                        .setUsage(media ? AudioAttributes.USAGE_MEDIA : AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .setAllowedCapturePolicy(isPrivate ? AudioAttributes.ALLOW_CAPTURE_BY_NONE : AudioAttributes.ALLOW_CAPTURE_BY_ALL).build())
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build()).build();
        speaker.play();
        byte[] talk = new byte[0];
        try (java.io.InputStream file = getAssets().open("talk.wav")) { talk = file.readAllBytes(); } catch (java.io.IOException e) { /* a tone then */ }
        short[] tone = new short[rate / 10], heard = new short[rate / 10];
        long position = 0;
        double sum = 0;
        for (int block = 0; block < seconds * 10; block++) {
            for (int i = 0; i < tone.length; i++, position++) {
                int at = 44 + (int) position * 2;
                if (talk.length > 0) tone[i] = at + 1 < talk.length ? (short) ((talk[at] & 0xff) | talk[at + 1] << 8) : 0;
                else tone[i] = (short) (400 * Math.sin(2 * Math.PI * 440 * position / rate));
            }
            speaker.write(tone, 0, tone.length);
            int count = microphone.read(heard, 0, heard.length, AudioRecord.READ_NON_BLOCKING);
            for (int i = 0; i < count; i++) sum += Math.abs(heard[i]);
        }
        Log.i("FakeCall", "own microphone " + (sum == 0 ? "SILENT" : "works"));
        microphone.release();
        speaker.release();
        audio.setMode(AudioManager.MODE_NORMAL);
    }
}
