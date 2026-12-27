// Carries text between Kotlin and Swift, and lets Swift's main thread be Android's.
#include "bridge.h"
#include <android/looper.h>
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// In Swift.
void baruch_perform(const char *command);
void baruch_reply(int id, const char *reply);

// From libdispatch, for apps with a main loop of their own.
int _dispatch_get_main_queue_handle_4CF(void);
void _dispatch_main_queue_callback_4CF(void *message);

static JavaVM *vm;
static jobject listener;
static jmethodID receive;

static int drain(int fd, int events, void *data) {
    (void)events; (void)data;
    // Left unread, it would call here again at once, for ever.
    uint64_t count;
    (void)!read(fd, &count, sizeof count);
    _dispatch_main_queue_callback_4CF(NULL);
    return 1;
}

static char *text(JNIEnv *env, jbyteArray bytes) {
    jsize length = (*env)->GetArrayLength(env, bytes);
    char *copy = malloc(length + 1);
    (*env)->GetByteArrayRegion(env, bytes, 0, length, (jbyte *)copy);
    copy[length] = 0;
    return copy;
}

void bridge_send(const char *kind, int id, const char *body) {
    JNIEnv *env;
    int attached = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK;
    if (!attached) (*vm)->AttachCurrentThread(vm, &env, NULL);
    jstring name = (*env)->NewStringUTF(env, kind);
    jsize length = strlen(body);
    jbyteArray bytes = (*env)->NewByteArray(env, length);
    (*env)->SetByteArrayRegion(env, bytes, 0, length, (const jbyte *)body);
    (*env)->CallVoidMethod(env, listener, receive, name, id, bytes);
    (*env)->DeleteLocalRef(env, bytes);
    (*env)->DeleteLocalRef(env, name);
    if (!attached) (*vm)->DetachCurrentThread(vm);
}

/// Once, on the main thread.
JNIEXPORT void JNICALL Java_com_elashvili_baruch_SharedCall_attach(JNIEnv *env, jobject self) {
    (*env)->GetJavaVM(env, &vm);
    ALooper_addFd(ALooper_forThread(), _dispatch_get_main_queue_handle_4CF(), ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, drain, NULL);
    listener = (*env)->NewGlobalRef(env, self);
    receive = (*env)->GetMethodID(env, (*env)->GetObjectClass(env, self), "receive", "(Ljava/lang/String;I[B)V");
}

/// On the main thread.
JNIEXPORT void JNICALL Java_com_elashvili_baruch_SharedCall_perform(JNIEnv *env, jobject self, jbyteArray command) {
    (void)self;
    char *json = text(env, command);
    baruch_perform(json);
    free(json);
}

JNIEXPORT void JNICALL Java_com_elashvili_baruch_SharedCall_reply(JNIEnv *env, jobject self, jint id, jbyteArray reply) {
    (void)self;
    char *json = text(env, reply);
    baruch_reply(id, json);
    free(json);
}
