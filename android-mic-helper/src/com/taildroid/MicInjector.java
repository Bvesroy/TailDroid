package com.taildroid;

import java.io.InputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.net.Socket;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Rootless Android 13-15 virtual microphone injector launched via `app_process`
 * under ADB shell (UID 2000), reading 48 kHz Int16 mono PCM from 127.0.0.1:<port>.
 */
public final class MicInjector {
    private static final int SAMPLE_RATE = 48000;
    private static final int ENCODING_PCM_16BIT = 2;
    private static final int CHANNEL_OUT_MONO = 4;
    private static final int RULE_MATCH_ATTRIBUTE_CAPTURE_PRESET = 0x2;
    private static final int ROUTE_FLAG_LOOP_BACK = 0x2;
    private static final int[] CAPTURE_PRESETS = {
        0, // DEFAULT
        1, // MIC
        5, // CAMCORDER
        6, // VOICE_RECOGNITION
        7, // VOICE_COMMUNICATION
        9  // UNPROCESSED
    };

    public static void main(String[] args) {
        int port = 28765;
        if (args.length > 0) {
            try {
                port = Integer.parseInt(args[0]);
            } catch (NumberFormatException ignored) {
            }
        }

        exemptHiddenApis();
        prepareMainLooper();

        final AtomicBoolean cleanedUp = new AtomicBoolean(false);
        Object audioManagerRef = null;
        Object policyRef = null;
        Object trackRef = null;

        try {
            Class<?> activityThreadClass = Class.forName("android.app.ActivityThread");
            Object activityThread = activityThreadClass.getMethod("systemMain").invoke(null);
            Object context = activityThreadClass.getMethod("getSystemContext").invoke(activityThread);

            Class<?> contextClass = Class.forName("android.content.Context");
            Object audioManager = contextClass.getMethod("getSystemService", String.class).invoke(context, "audio");
            audioManagerRef = audioManager;

            Object format = buildAudioFormat();
            Object mixingRule = buildMixingRule();
            Object mix = buildAudioMix(mixingRule, format);
            Object policy = buildAudioPolicy(contextClass, context, mix);
            policyRef = policy;

            Class<?> audioManagerClass = Class.forName("android.media.AudioManager");
            Class<?> audioPolicyClass = Class.forName("android.media.audiopolicy.AudioPolicy");
            int status = (Integer) audioManagerClass
                .getMethod("registerAudioPolicy", audioPolicyClass)
                .invoke(audioManager, policy);
            if (status != 0) {
                System.err.println("TAILDROID_MIC_ERROR: registerAudioPolicy returned " + status);
                System.exit(2);
            }

            Class<?> audioMixClass = Class.forName("android.media.audiopolicy.AudioMix");
            Object track = audioPolicyClass
                .getMethod("createAudioTrackSource", audioMixClass)
                .invoke(policy, mix);
            trackRef = track;

            Class<?> audioTrackClass = Class.forName("android.media.AudioTrack");
            Method playMethod = audioTrackClass.getMethod("play");
            Method writeMethod = audioTrackClass.getMethod("write", byte[].class, int.class, int.class);
            playMethod.invoke(track);

            final Object finalAM = audioManagerRef;
            final Object finalPolicy = policyRef;
            final Object finalTrack = trackRef;
            Runtime.getRuntime().addShutdownHook(new Thread(() ->
                cleanup(cleanedUp, finalAM, finalPolicy, finalTrack)
            ));

            System.out.println("TAILDROID_MIC_READY port=" + port);
            System.out.flush();

            try (Socket socket = connectWithRetry("127.0.0.1", port, 5000);
                 InputStream in = socket.getInputStream()) {
                byte[] buf = new byte[1920]; // 20ms @ 48kHz mono 16-bit
                int n;
                while ((n = in.read(buf)) != -1) {
                    if (n > 0) {
                        writeMethod.invoke(track, buf, 0, n);
                    }
                }
            }
        } catch (Throwable t) {
            System.err.println("TAILDROID_MIC_ERROR: " + t);
            t.printStackTrace(System.err);
            System.exit(1);
        } finally {
            cleanup(cleanedUp, audioManagerRef, policyRef, trackRef);
        }
    }

    private static Socket connectWithRetry(String host, int port, long timeoutMs) throws Exception {
        long deadline = System.currentTimeMillis() + timeoutMs;
        Exception lastErr = null;
        while (System.currentTimeMillis() < deadline) {
            try {
                return new Socket(host, port);
            } catch (Exception e) {
                lastErr = e;
                Thread.sleep(150);
            }
        }
        throw lastErr != null ? lastErr : new RuntimeException("Timed out connecting to " + host + ":" + port);
    }

    private static void cleanup(AtomicBoolean done, Object audioManager, Object policy, Object track) {
        if (!done.compareAndSet(false, true)) {
            return;
        }
        if (track != null) {
            try {
                Class<?> audioTrackClass = Class.forName("android.media.AudioTrack");
                audioTrackClass.getMethod("stop").invoke(track);
                audioTrackClass.getMethod("release").invoke(track);
            } catch (Throwable ignored) {
            }
        }
        if (audioManager != null && policy != null) {
            try {
                Class<?> audioManagerClass = Class.forName("android.media.AudioManager");
                Class<?> audioPolicyClass = Class.forName("android.media.audiopolicy.AudioPolicy");
                audioManagerClass.getMethod("unregisterAudioPolicy", audioPolicyClass).invoke(audioManager, policy);
                System.out.println("TAILDROID_MIC_UNREGISTERED");
            } catch (Throwable ignored) {
            }
        }
    }

    private static void exemptHiddenApis() {
        try {
            Class<?> vmRuntimeClass = Class.forName("dalvik.system.VMRuntime");
            Object runtime = vmRuntimeClass.getMethod("getRuntime").invoke(null);
            vmRuntimeClass.getMethod("setHiddenApiExemptions", String[].class)
                .invoke(runtime, (Object) new String[]{"L"});
        } catch (Throwable ignored) {
        }
    }

    private static void prepareMainLooper() {
        try {
            Class<?> looperClass = Class.forName("android.os.Looper");
            looperClass.getMethod("prepareMainLooper").invoke(null);
        } catch (Throwable ignored) {
        }
    }

    private static Object buildAudioFormat() throws Exception {
        Class<?> builderClass = Class.forName("android.media.AudioFormat$Builder");
        Object builder = builderClass.getConstructor().newInstance();
        builderClass.getMethod("setEncoding", int.class).invoke(builder, ENCODING_PCM_16BIT);
        builderClass.getMethod("setSampleRate", int.class).invoke(builder, SAMPLE_RATE);
        builderClass.getMethod("setChannelMask", int.class).invoke(builder, CHANNEL_OUT_MONO);
        return builderClass.getMethod("build").invoke(builder);
    }

    private static Object buildMixingRule() throws Exception {
        Class<?> attrBuilderClass = Class.forName("android.media.AudioAttributes$Builder");
        Class<?> attrClass = Class.forName("android.media.AudioAttributes");
        Class<?> ruleBuilderClass = Class.forName("android.media.audiopolicy.AudioMixingRule$Builder");
        Object ruleBuilder = ruleBuilderClass.getConstructor().newInstance();

        Method setCapturePreset = attrBuilderClass.getMethod("setCapturePreset", int.class);
        Method buildAttr = attrBuilderClass.getMethod("build");
        Method addRule = ruleBuilderClass.getMethod("addRule", attrClass, int.class);

        for (int preset : CAPTURE_PRESETS) {
            Object ab = attrBuilderClass.getConstructor().newInstance();
            setCapturePreset.invoke(ab, preset);
            Object attr = buildAttr.invoke(ab);
            addRule.invoke(ruleBuilder, attr, RULE_MATCH_ATTRIBUTE_CAPTURE_PRESET);
        }
        return ruleBuilderClass.getMethod("build").invoke(ruleBuilder);
    }

    private static Object buildAudioMix(Object mixingRule, Object format) throws Exception {
        Class<?> ruleClass = Class.forName("android.media.audiopolicy.AudioMixingRule");
        Class<?> formatClass = Class.forName("android.media.AudioFormat");
        Class<?> mixBuilderClass = Class.forName("android.media.audiopolicy.AudioMix$Builder");
        Constructor<?> ctor = mixBuilderClass.getConstructor(ruleClass);
        Object builder = ctor.newInstance(mixingRule);
        mixBuilderClass.getMethod("setFormat", formatClass).invoke(builder, format);
        mixBuilderClass.getMethod("setRouteFlags", int.class).invoke(builder, ROUTE_FLAG_LOOP_BACK);
        return mixBuilderClass.getMethod("build").invoke(builder);
    }

    private static Object buildAudioPolicy(Class<?> contextClass, Object context, Object mix) throws Exception {
        Class<?> mixClass = Class.forName("android.media.audiopolicy.AudioMix");
        Class<?> policyBuilderClass = Class.forName("android.media.audiopolicy.AudioPolicy$Builder");
        Object builder = policyBuilderClass.getConstructor(contextClass).newInstance(context);
        policyBuilderClass.getMethod("addMix", mixClass).invoke(builder, mix);
        return policyBuilderClass.getMethod("build").invoke(builder);
    }
}
