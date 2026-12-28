// Connects the app to Device.java, which does what the app asks of the phone.
#include <jni.h>
#include <stddef.h>
#include <stdint.h>

static JavaVM *machine;
static jclass device;
static jmethodID first_method, call_method;

/// Runs when Android loads the app, because only then can native code find the app's own classes.
void onevein_register(uint64_t vm) {
    machine = (JavaVM *)(uintptr_t)vm;
    JNIEnv *env = NULL;
    if ((*machine)->GetEnv(machine, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return;
    jclass found = (*env)->FindClass(env, "dev/onevein/Device");
    if (!found) return;
    device = (*env)->NewGlobalRef(env, found);
    first_method = (*env)->GetStaticMethodID(env, device, "first", "()[B");
    call_method = (*env)->GetStaticMethodID(env, device, "call", "([B)V");
}

/// The app runs on a Java thread, so its `JNIEnv` is always there.
static JNIEnv *java(void) {
    JNIEnv *env = NULL;
    return device && (*machine)->GetEnv(machine, (void **)&env, JNI_VERSION_1_6) == JNI_OK ? env : NULL;
}

/// Writes what the app should know before it draws. Returns the length, and writes nothing if `room` is
/// too small. What Java says once stays here until there is room for it.
uint64_t onevein_first(uint8_t *out, size_t room) {
    static jbyteArray kept;
    JNIEnv *env = java();
    if (!env) return 0;
    if (!kept) {
        jbyteArray bytes = (*env)->CallStaticObjectMethod(env, device, first_method);
        if ((*env)->ExceptionCheck(env)) { (*env)->ExceptionDescribe(env); (*env)->ExceptionClear(env); return 0; }
        if (!bytes) return 0;
        kept = (*env)->NewGlobalRef(env, bytes);
        (*env)->DeleteLocalRef(env, bytes);
    }
    jsize length = (*env)->GetArrayLength(env, kept);
    if ((size_t)length > room) return (uint64_t)length;
    if (length > 0) (*env)->GetByteArrayRegion(env, kept, 0, length, (jbyte *)out);
    (*env)->DeleteGlobalRef(env, kept);
    kept = NULL;
    return (uint64_t)length;
}

/// Does what the app asked for. `bytes` holds messages that follow each other.
void onevein_call(const uint8_t *bytes, size_t length) {
    JNIEnv *env = java();
    if (!env || length > INT32_MAX) return;
    jbyteArray copy = (*env)->NewByteArray(env, (jsize)length);
    if (copy) {
        (*env)->SetByteArrayRegion(env, copy, 0, (jsize)length, (const jbyte *)bytes);
        (*env)->CallStaticVoidMethod(env, device, call_method, copy);
        (*env)->DeleteLocalRef(env, copy);
    }
    if ((*env)->ExceptionCheck(env)) { (*env)->ExceptionDescribe(env); (*env)->ExceptionClear(env); }
}
