// Carries bytes between PhoneCore.kt and the Blood core (exports_phone.blood). It keeps nothing: each call copies what goes in, and gives back
// a new array or nothing. Text is UTF-8 in arrays, because JNI's own strings have another form of it.
#include "baruch_core.h"
#include <jni.h>
#include <stdlib.h>

#define CALL(type, name) JNIEXPORT type JNICALL Java_com_elashvili_baruch_PhoneCore_##name

/// Null with an exception waiting if there is no memory for it. An empty array has a pointer too.
static uint8_t *copy(JNIEnv *env, jbyteArray from, jsize *length) {
    *length = (*env)->GetArrayLength(env, from);
    uint8_t *bytes = malloc(*length ? *length : 1);
    if (!bytes) {
        jclass error = (*env)->FindClass(env, "java/lang/OutOfMemoryError");
        if (error) (*env)->ThrowNew(env, error, "An event for the core");
        return NULL;
    }
    (*env)->GetByteArrayRegion(env, from, 0, *length, (jbyte *)bytes);
    if (!(*env)->ExceptionCheck(env)) return bytes;
    free(bytes);
    return NULL;
}

/// A handle, or 0.
CALL(jlong, create)(JNIEnv *env, jclass self, jbyteArray setUp, jlong ms, jdouble date) {
    (void)self;
    jsize length;
    uint8_t *bytes = copy(env, setUp, &length);
    if (!bytes) return 0;
    jlong handle = (jlong)baruch_phone_new(bytes, length, ms, date);
    free(bytes);
    return baruch_core_last_trap_code() ? 0 : handle;
}

/// What is to be done, or null after a trap, when nothing has changed. What went wrong is in `why`, without anything from the event.
CALL(jbyteArray, step)(JNIEnv *env, jclass self, jlong handle, jbyteArray event, jint care, jintArray why) {
    (void)self;
    jsize length;
    uint8_t *bytes = copy(env, event, &length);
    if (!bytes) return NULL;
    int64_t wanted = baruch_phone_step(handle, bytes, length, care);
    free(bytes);
    jint trap = baruch_core_last_trap_code();
    if (!trap && wanted < 0) trap = -1;
    if (trap) {
        (*env)->SetIntArrayRegion(env, why, 0, 1, &trap);
        return NULL;
    }
    // Asked for first: what the core gives away is gone from there.
    jbyteArray out = (*env)->NewByteArray(env, (jsize)wanted);
    uint8_t *result = out ? malloc(wanted ? wanted : 1) : NULL;
    if (!result) {
        jclass error = out ? (*env)->FindClass(env, "java/lang/OutOfMemoryError") : NULL;
        if (error) (*env)->ThrowNew(env, error, "What the core wants done");
        return NULL;
    }
    baruch_phone_out(handle, result, wanted);
    (*env)->SetByteArrayRegion(env, out, 0, (jsize)wanted, (const jbyte *)result);
    free(result);
    return out;
}

CALL(void, close)(JNIEnv *env, jclass self, jlong handle) {
    (void)env; (void)self;
    baruch_phone_free(handle);
}
