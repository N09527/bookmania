// A test of the app's JVM shim (ios/Bookmania/Extensions/Runtime/bm_jvm.c) without the app: it starts the embedded
// VM with the extension host the way ExtensionRuntime.swift does, asks host.hello, and checks the answer. Built for
// the iOS simulator against the runtime's package and run there by .github/workflows/ios.yml.
//   bm_jvm_smoke JAVA_HOME HOST_JAR OPTIONS_FILE WORK_DIR
// Exit status: 0 when the host answered with an OpenJ9 VM, 1 otherwise.
#include "bm_jvm.h"

#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t answered = PTHREAD_COND_INITIALIZER;
static char *reply;

static void on_complete(void *context, int64_t id, const uint8_t *bytes, size_t length) {
    (void)context;
    pthread_mutex_lock(&lock);
    if (id == 1 && !reply) {
        reply = malloc(length + 1);
        memcpy(reply, bytes, length);
        reply[length] = 0;
    }
    pthread_cond_broadcast(&answered);
    pthread_mutex_unlock(&lock);
}

static void on_emit(void *context, const uint8_t *bytes, size_t length) {
    (void)context;
    printf("event: %.*s\n", (int)(length > 300 ? 300 : length), (const char *)bytes);
}

static void on_fetch(void *context, int64_t id, const uint8_t *meta, size_t meta_length, const uint8_t *body,
                     size_t body_length, int has_body) {
    (void)context; (void)body; (void)body_length; (void)has_body;
    printf("fetch %lld (not expected here): %.*s\n", (long long)id, (int)meta_length, (const char *)meta);
}

static void on_fetch_cancel(void *context, int64_t id) {
    (void)context;
    printf("fetch cancel %lld\n", (long long)id);
}

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static double footprint_mb(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return info.phys_footprint / 1048576.0;
}

/// `text` with every `name` replaced by `value`, in `out`.
static void replace_all(char *out, size_t size, const char *text, const char *name, const char *value) {
    size_t used = 0, name_length = strlen(name), value_length = strlen(value);
    out[0] = 0;
    for (const char *p = text; *p && used + 1 < size;) {
        if (!strncmp(p, name, name_length) && used + value_length + 1 < size) {
            memcpy(out + used, value, value_length);
            used += value_length;
            p += name_length;
        } else {
            out[used++] = *p++;
        }
        out[used] = 0;
    }
}

int main(int argc, char **argv) {
    if (argc != 5) {
        fprintf(stderr, "usage: bm_jvm_smoke JAVA_HOME HOST_JAR OPTIONS_FILE WORK_DIR\n");
        return 64;
    }
    const char *home = argv[1], *jar = argv[2], *work = argv[4];
    char data[1024], cache[1024], tmp[1024];
    snprintf(data, sizeof data, "%s/data", work);
    snprintf(cache, sizeof cache, "%s/cache", work);
    snprintf(tmp, sizeof tmp, "%s/tmp", work);
    mkdir(work, 0755);
    mkdir(data, 0755);
    mkdir(cache, 0755);
    mkdir(tmp, 0755);

    // As ExtensionRuntime.options(_:): the common options, then the runtime's file with its folders filled in.
    char *options[128];
    int count = 0;
    char buffer[4096];
    snprintf(buffer, sizeof buffer, "-Djava.class.path=%s", jar); options[count++] = strdup(buffer);
    snprintf(buffer, sizeof buffer, "-Djava.io.tmpdir=%s", tmp); options[count++] = strdup(buffer);
    snprintf(buffer, sizeof buffer, "-Duser.home=%s", data); options[count++] = strdup(buffer);
    options[count++] = strdup("-Xmx512m");
    options[count++] = strdup("-Djava.awt.headless=true");
    options[count++] = strdup("-Dfile.encoding=UTF-8");
    snprintf(buffer, sizeof buffer, "-Djava.home=%s", home); options[count++] = strdup(buffer);
    FILE *file = fopen(argv[3], "r");
    if (!file) {
        perror(argv[3]);
        return 1;
    }
    char line[2048], a[4096], b[4096];
    while (fgets(line, sizeof line, file) && count < 120) {
        char *start = line, *end;
        while (*start == ' ' || *start == '\t') start++;
        end = start + strlen(start);
        while (end > start && (end[-1] == '\n' || end[-1] == '\r' || end[-1] == ' ' || end[-1] == '\t')) *--end = 0;
        if (!*start || *start == '#') continue;
        replace_all(a, sizeof a, start, "${dataDir}", data);
        replace_all(b, sizeof b, a, "${cacheDir}", cache);
        replace_all(a, sizeof a, b, "${tmpDir}", tmp);
        replace_all(b, sizeof b, a, "${javaHome}", home);
        options[count++] = strdup(b);
    }
    fclose(file);
    for (int i = 0; i < count; i++) printf("option: %s\n", options[i]);

    char config[4096];
    snprintf(config, sizeof config, "{\"dataDir\":\"%s\",\"cacheDir\":\"%s\",\"tmpDir\":\"%s\"}", data, cache, tmp);
    bm_jvm_callbacks callbacks = {NULL, on_complete, on_emit, on_fetch, on_fetch_cancel};
    char error[1024] = "";
    printf("included: %d\n", bm_jvm_included());
    double before = footprint_mb(), started = now();
    if (bm_jvm_start((const char *const *)options, count, (const uint8_t *)config, strlen(config), callbacks, error,
                     sizeof error) != 0) {
        printf("FAIL: %s\n", error);
        return 1;
    }
    double ready = now();
    printf("host ready in %.2f s; footprint %.0f MB before, %.0f MB after\n", ready - started, before, footprint_mb());

    const char *hello = "{\"id\":\"1\",\"method\":\"host.hello\",\"params\":{}}";
    if (bm_jvm_call(1, (const uint8_t *)hello, strlen(hello)) != 0) {
        printf("FAIL: the call was not queued\n");
        return 1;
    }
    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    deadline.tv_sec += 300;
    pthread_mutex_lock(&lock);
    while (!reply && pthread_cond_timedwait(&answered, &lock, &deadline) == 0) {}
    pthread_mutex_unlock(&lock);
    if (!reply) {
        printf("FAIL: no answer to host.hello within 300 s\n");
        return 1;
    }
    printf("hello answered in %.2f s; footprint %.0f MB\n", now() - ready, footprint_mb());
    printf("reply: %s\n", reply);
    if (!strstr(reply, "OpenJ9")) {
        printf("FAIL: the answer does not name OpenJ9\n");
        return 1;
    }
    printf("BM_JVM SMOKE OK\n");
    fflush(stdout);
    _exit(0);
}
