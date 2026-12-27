package com.elashvili.baruch.helper;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioRecord;
import android.media.AudioRecordingConfiguration;
import android.media.MediaRecorder;
import android.content.Context;

import java.lang.reflect.Method;

/** One stream of sound from the phone, 16-bit mono. */
abstract class Source {
    /** What speech models take, and the most Android allows for `Playback`. */
    static final int RATE = 16_000;
    private static final AudioFormat FORMAT = new AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(RATE).setChannelMask(AudioFormat.CHANNEL_IN_MONO).build();

    protected AudioRecord record;

    /** Opens it without starting. */
    abstract void open() throws Exception;

    void start() {
        record.startRecording();
        if (record.getRecordingState() != AudioRecord.RECORDSTATE_RECORDING) throw new IllegalStateException("didn't start");
    }

    int read(short[] into) { return record.read(into, 0, into.length, AudioRecord.READ_NON_BLOCKING); }

    /** Android hands out silence, without an error, to a recording it doesn't allow at the moment. */
    boolean isSilenced() {
        AudioRecordingConfiguration now = record.getActiveRecordingConfiguration();
        return now != null && now.isClientSilenced();
    }

    void close() { if (record != null) record.release(); }

    static Source of(String name) {
        switch (name) {
            case "uplink": return new Input(MediaRecorder.AudioSource.VOICE_UPLINK);
            case "downlink": return new Input(MediaRecorder.AudioSource.VOICE_DOWNLINK);
            case "call": return new Input(MediaRecorder.AudioSource.VOICE_CALL);
            case "mic": return new Input(MediaRecorder.AudioSource.VOICE_RECOGNITION);
            case "mic-comm": return new Input(MediaRecorder.AudioSource.VOICE_COMMUNICATION);
            case "playback": return new Playback(AudioAttributes.USAGE_VOICE_COMMUNICATION, AudioAttributes.USAGE_MEDIA);
            case "playback-call": return new Playback(AudioAttributes.USAGE_VOICE_COMMUNICATION);
            default: throw new IllegalArgumentException("No such source: " + name);
        }
    }

    /** The microphone, or one side of a phone call. */
    private static final class Input extends Source {
        private final int source;
        Input(int source) { this.source = source; }

        @Override void open() throws Exception {
            int least = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
            record = new AudioRecord.Builder().setContext(ShellContext.get()).setAudioSource(source).setAudioFormat(FORMAT)
                    .setBufferSizeInBytes(Math.max(8 * least, RATE)).build();
        }
    }

    /**
     * What apps play for a call or as media, while it still plays on the phone. An internet call such as WhatsApp's has no
     * downlink, so the other side is heard here. Android's classes for it are hidden, so they are looked up by name.
     * After scrcpy's AudioPlaybackCapture.java (Apache License 2.0).
     */
    private static final class Playback extends Source {
        private Class<?> policyClass;
        private Object policy;
        private final int[] usages;
        Playback(int... usages) { this.usages = usages; }

        @Override void open() throws Exception {
            String at = "android.media.audiopolicy.";
            Class<?> ruleClass = Class.forName(at + "AudioMixingRule"), ruleBuilder = Class.forName(at + "AudioMixingRule$Builder");
            Object rule = ruleBuilder.getConstructor().newInstance();
            ruleBuilder.getMethod("setTargetMixRole", int.class).invoke(rule, ruleClass.getField("MIX_ROLE_PLAYERS").getInt(null));
            int byUsage = ruleClass.getField("RULE_MATCH_ATTRIBUTE_USAGE").getInt(null);
            for (int usage : usages) {
                ruleBuilder.getMethod("addMixRule", int.class, Object.class)
                        .invoke(rule, byUsage, new AudioAttributes.Builder().setUsage(usage).build());
            }
            ruleBuilder.getMethod("voiceCommunicationCaptureAllowed", boolean.class).invoke(rule, true);
            ruleBuilder.getMethod("allowPrivilegedPlaybackCapture", boolean.class).invoke(rule, true);

            Class<?> mixClass = Class.forName(at + "AudioMix"), mixBuilder = Class.forName(at + "AudioMix$Builder");
            Object mix = mixBuilder.getConstructor(ruleClass).newInstance(ruleBuilder.getMethod("build").invoke(rule));
            mixBuilder.getMethod("setFormat", AudioFormat.class).invoke(mix, FORMAT);
            mixBuilder.getMethod("setRouteFlags", int.class).invoke(mix, mixClass.getField("ROUTE_FLAG_LOOP_BACK_RENDER").getInt(null));
            Object built = mixBuilder.getMethod("build").invoke(mix);

            policyClass = Class.forName(at + "AudioPolicy");
            Class<?> policyBuilder = Class.forName(at + "AudioPolicy$Builder");
            Object builder = policyBuilder.getConstructor(Context.class).newInstance(ShellContext.get());
            policyBuilder.getMethod("addMix", mixClass).invoke(builder, built);
            Object made = policyBuilder.getMethod("build").invoke(builder);
            Method register = AudioManager.class.getDeclaredMethod("registerAudioPolicyStatic", policyClass);
            register.setAccessible(true);
            int result = (int) register.invoke(null, made);
            if (result != 0) throw new IllegalStateException("registerAudioPolicy returned " + result);
            policy = made;
            record = (AudioRecord) policyClass.getMethod("createAudioRecordSink", mixClass).invoke(policy, built);
        }

        @Override void close() {
            super.close();
            if (policy == null) return;
            try {
                Method method = AudioManager.class.getDeclaredMethod("unregisterAudioPolicyAsyncStatic", policyClass);
                method.setAccessible(true);
                method.invoke(null, policy);
            } catch (ReflectiveOperationException e) { System.err.println("Playback capture didn't close: " + e); }
            policy = null;
        }
    }
}
