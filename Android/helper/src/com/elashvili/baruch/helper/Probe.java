package com.elashvili.baruch.helper;

import android.os.Looper;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;

/**
 * Records several sources at once into WAV files and prints how loud each is and how many seconds of it arrived, to see what this phone lets us hear.
 * Usage: Probe FOLDER SECONDS SOURCE... It also stops when a file named "stop" appears in the folder.
 */
public final class Probe {
    private static final class Track {
        final String name;
        final Source source;
        RandomAccessFile file;
        long frames, peak;
        double sum;       // since the last line printed
        long counted;
        long loudBlocks;  // tenths of a second with sound, over the whole recording
        boolean silenced;

        Track(String name) { this.name = name; source = Source.of(name); }

        void write(short[] samples, int count) throws IOException {
            ByteBuffer bytes = ByteBuffer.allocate(count * 2).order(ByteOrder.LITTLE_ENDIAN);
            double block = 0;
            for (int i = 0; i < count; i++) {
                bytes.putShort(samples[i]);
                block += (double) samples[i] * samples[i];
                peak = Math.max(peak, Math.abs((long) samples[i]));
            }
            file.write(bytes.array());
            frames += count; counted += count; sum += block;
            if (Math.sqrt(block / count) > 60) loudBlocks++;
        }

        String level() {
            if (counted == 0) return String.format("%8s %5.1fs", "no data", frames / (double) Source.RATE);
            double rms = Math.sqrt(sum / counted);
            sum = 0; counted = 0;
            String loud = rms < 1 ? "silent" : String.format("%.0f dB", 20 * Math.log10(rms / 32768));
            return String.format("%8s %5.1fs", loud, frames / (double) Source.RATE);
        }

        void finish() throws IOException {
            ByteBuffer head = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN);
            int bytes = (int) (frames * 2);
            head.put("RIFF".getBytes()).putInt(36 + bytes).put("WAVEfmt ".getBytes()).putInt(16).putShort((short) 1).putShort((short) 1)
                    .putInt(Source.RATE).putInt(Source.RATE * 2).putShort((short) 2).putShort((short) 16).put("data".getBytes()).putInt(bytes);
            file.seek(0);
            file.write(head.array());
            file.close();
        }
    }

    public static void main(String[] args) throws Exception {
        Looper.prepareMainLooper();
        File folder = new File(args[0]);
        folder.mkdirs();
        File stop = new File(folder, "stop");
        stop.delete();
        long seconds = Long.parseLong(args[1]);

        List<Track> tracks = new ArrayList<>();
        for (int i = 2; i < args.length; i++) {
            Track track = new Track(args[i]);
            try {
                track.source.open();
                track.source.start();
                track.file = new RandomAccessFile(new File(folder, track.name + ".wav"), "rw");
                track.file.setLength(0);
                track.file.write(new byte[44]);
                tracks.add(track);
            } catch (Throwable e) {
                Throwable cause = e.getCause() != null ? e.getCause() : e;
                System.out.println(track.name + ": can't open: " + cause);
                track.source.close();
            }
        }
        StringBuilder names = new StringBuilder("   time");
        for (Track track : tracks) names.append(String.format("%16s", track.name));
        System.out.println(names);

        short[] buffer = new short[Source.RATE / 10];
        long began = System.nanoTime(), printed = began;
        while (!stop.exists() && System.nanoTime() - began < seconds * 1_000_000_000L) {
            for (Track track : tracks) {
                for (int count; (count = track.source.read(buffer)) > 0; ) track.write(buffer, count);
                track.silenced |= track.source.isSilenced();
            }
            Thread.sleep(50);
            if (System.nanoTime() - printed > 2_000_000_000L) {
                printed = System.nanoTime();
                StringBuilder line = new StringBuilder(String.format("%6ds", (printed - began) / 1_000_000_000L));
                for (Track track : tracks) line.append(" ").append(track.level());
                System.out.println(line);
            }
        }
        for (Track track : tracks) {
            track.source.close();
            track.finish();
            System.out.printf("%s: %.1f s, peak %d, blocks with sound %d%s%n", track.name, track.frames / (double) Source.RATE,
                    track.peak, track.loudBlocks, track.silenced ? ", SILENCED by Android at some point" : "");
        }
        System.exit(0);
    }
}
