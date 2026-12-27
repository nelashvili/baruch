package com.elashvili.baruch.helper;

import android.os.Looper;

/** Follows both sides and prints what is heard, keeping nothing. Usage: SideTest PHONE|INTERNET SECONDS */
public final class SideTest {
    public static void main(String[] args) throws Exception {
        Looper.prepareMainLooper();
        Side.Kind kind = Side.Kind.valueOf(args[0]);
        Side[] sides = {Side.me(kind), Side.them(kind)};
        double[] sum = new double[2];
        long[] count = new long[2];
        for (Side side : sides) side.start();
        long began = System.nanoTime();
        for (int second = 2; second <= Integer.parseInt(args[1]); ) {
            for (int i = 0; i < 2; i++) {
                short[] block = sides[i].read();
                for (short sample : block) sum[i] += (double) sample * sample;
                count[i] += block.length;
            }
            Thread.sleep(50);
            if (System.nanoTime() - began < second * 1_000_000_000L) continue;
            StringBuilder line = new StringBuilder(String.format("%3ds", second));
            for (int i = 0; i < 2; i++) {
                double rms = count[i] == 0 ? 0 : Math.sqrt(sum[i] / count[i]);
                line.append(String.format("   %s %-15s %s", sides[i].name, sides[i].sourceName(),
                        rms < 0.5 ? " silent" : String.format("%4.0f dB", 20 * Math.log10(rms / 32768))));
                sum[i] = 0; count[i] = 0;
            }
            System.out.println(line);
            second += 2;
        }
        for (Side side : sides) side.close();
        System.exit(0);
    }
}
