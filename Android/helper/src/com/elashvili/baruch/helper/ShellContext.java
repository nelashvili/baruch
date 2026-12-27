package com.elashvili.baruch.helper;

import android.app.Application;
import android.app.Instrumentation;
import android.content.AttributionSource;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.pm.ApplicationInfo;
import android.os.Process;

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;

/**
 * Lets a program started from adb's shell use Android's audio classes, which expect to run inside an app. It says it is
 * "com.android.shell", which it is: that package holds the permission to record calls.
 *
 * The approach is scrcpy's (Workarounds.java and FakeContext.java, Apache License 2.0, github.com/Genymobile/scrcpy).
 */
final class ShellContext extends ContextWrapper {
    static final String PACKAGE = "com.android.shell";
    private static ShellContext instance;

    private ShellContext(Context base) { super(base); }

    static synchronized ShellContext get() throws ReflectiveOperationException {
        if (instance != null) return instance;
        Class<?> threadClass = Class.forName("android.app.ActivityThread");
        Object thread = create(threadClass);
        set(threadClass, null, "sCurrentActivityThread", thread);
        set(threadClass, thread, "mSystemThread", true);

        Class<?> controllerClass = Class.forName("android.app.ConfigurationController");
        Constructor<?> controller = controllerClass.getDeclaredConstructor(Class.forName("android.app.ActivityThreadInternal"));
        controller.setAccessible(true);
        set(threadClass, thread, "mConfigurationController", controller.newInstance(thread));

        Class<?> bindClass = Class.forName("android.app.ActivityThread$AppBindData");
        Object bind = create(bindClass);
        ApplicationInfo info = new ApplicationInfo();
        info.packageName = PACKAGE;
        set(bindClass, bind, "appInfo", info);
        set(threadClass, thread, "mBoundApplication", bind);

        instance = new ShellContext((Context) threadClass.getDeclaredMethod("getSystemContext").invoke(thread));
        set(threadClass, thread, "mInitialApplication", Instrumentation.newApplication(Application.class, instance));
        return instance;
    }

    private static Object create(Class<?> type) throws ReflectiveOperationException {
        Constructor<?> constructor = type.getDeclaredConstructor();
        constructor.setAccessible(true);
        return constructor.newInstance();
    }

    private static void set(Class<?> type, Object target, String name, Object value) throws ReflectiveOperationException {
        Field field = type.getDeclaredField(name);
        field.setAccessible(true);
        field.set(target, value);
    }

    @Override public String getPackageName() { return PACKAGE; }
    @Override public String getOpPackageName() { return PACKAGE; }
    @Override public Context getApplicationContext() { return this; }
    @Override public Context createPackageContext(String name, int flags) { return this; }
    @Override public int getDeviceId() { return 0; }
    @Override public AttributionSource getAttributionSource() {
        return new AttributionSource.Builder(Process.SHELL_UID).setPackageName(PACKAGE).build();
    }
}
