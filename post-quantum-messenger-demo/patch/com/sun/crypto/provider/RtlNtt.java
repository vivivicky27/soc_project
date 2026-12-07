package com.sun.crypto.provider;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.ProviderException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

public final class RtlNtt {
    private static final int Q = 3329;
    private static final int N = 256;
    private static final int MAX_OUTPUT = 4096;

    private RtlNtt() {}

    static void transform(short[] polynomial, boolean inverse) {
        String image = System.getProperty("pqc.rtl.image");
        if (image == null || image.isBlank()) {
            throw new ProviderException("ML-KEM requires the RTL simulator image.");
        }

        var request = new StringBuilder(inverse ? "1\n" : "0\n");
        for (short coefficient : polynomial) {
            request.append(Math.floorMod(coefficient, Q)).append('\n');
        }

        Process simulator = null;
        try {
            simulator = new ProcessBuilder(System.getProperty("pqc.vvp", "vvp"), image)
                    .redirectError(ProcessBuilder.Redirect.DISCARD).start();
            Process child = simulator;
            var result = new FutureTask<>(() -> {
                try (var input = child.getOutputStream()) {
                    input.write(request.toString().getBytes(StandardCharsets.US_ASCII));
                }
                try (var output = child.getInputStream()) {
                    byte[] response = output.readNBytes(MAX_OUTPUT);
                    if (response.length == MAX_OUTPUT) {
                        throw new IOException("Oversized RTL response.");
                    }
                    return new String(response, StandardCharsets.US_ASCII).lines().toList();
                }
            });
            Thread.startVirtualThread(result);

            if (!simulator.waitFor(15, TimeUnit.SECONDS)) {
                throw new TimeoutException("RTL NTT simulation timed out.");
            }
            var lines = result.get(1, TimeUnit.SECONDS);
            if (simulator.exitValue() != 0 || lines.size() != N) {
                throw new IOException("RTL simulator returned an incomplete or invalid transform.");
            }
            short[] transformed = new short[N];
            for (int i = 0; i < N; i++) {
                int value = Integer.parseInt(lines.get(i).trim());
                if (value < 0 || value >= Q) {
                    throw new IOException("RTL coefficient is out of range.");
                }
                transformed[i] = (short) value;
            }
            System.arraycopy(transformed, 0, polynomial, 0, N);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new ProviderException("RTL NTT simulation interrupted.", e);
        } catch (Exception e) {
            throw new ProviderException("RTL NTT simulation failed.", e);
        } finally {
            if (simulator != null && simulator.isAlive()) {
                simulator.destroyForcibly();
            }
        }
    }
}
