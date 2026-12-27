package com.elashvili.baruch.helper;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;

/** Plays a quiet tone the way a call app plays the other side, to test `Source`'s playback. Usage: Tone SECONDS */
public final class Tone {
    public static void main(String[] args) throws Exception {
        android.os.Looper.prepareMainLooper();
        ShellContext.get();
        int rate = 48_000, seconds = Integer.parseInt(args[0]);
        short[] samples = new short[rate * seconds];
        for (int i = 0; i < samples.length; i++) samples[i] = (short) (600 * Math.sin(2 * Math.PI * 440 * i / rate));
        AudioTrack track = new AudioTrack.Builder().setContext(ShellContext.get())
                .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setBufferSizeInBytes(rate).build();
        track.play();
        track.write(samples, 0, samples.length);
        Thread.sleep(500);
        track.release();
        System.exit(0);
    }
}
