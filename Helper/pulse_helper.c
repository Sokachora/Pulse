// Pulse privileged fan helper.
//
// Runs as root from a LaunchDaemon, owns the AppleSMC user client, and exposes
// a tiny line-based Unix socket protocol. It deliberately has no Swift
// runtime and no third-party dependencies. The 80-byte SMCKeyData layout is
// validated at compile time and again by the app.

#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define SOCKET_PATH "/var/run/com.sokach.pulse.helper.sock"
#define UID_PATH "/Library/Application Support/Pulse/allowed-uid"
#define KERNEL_INDEX_SMC 2
#define SMC_CMD_READ_BYTES 5
#define SMC_CMD_WRITE_BYTES 6
#define SMC_CMD_READ_KEYINFO 9
#define WATCHDOG_SECONDS 45

typedef struct {
    uint8_t major;
    uint8_t minor;
    uint8_t build;
    uint8_t reserved[1];
    uint16_t release;
} SMCVersion;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
    uint8_t padding[3];
} SMCKeyInfoData;

typedef struct {
    uint32_t key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData;

_Static_assert(sizeof(SMCKeyData) == 80, "SMCKeyData must be 80 bytes");
_Static_assert(offsetof(SMCKeyData, result) == 40, "result must be at 40");
_Static_assert(offsetof(SMCKeyData, bytes) == 48, "bytes must be at 48");

static io_connect_t smc_conn = 0;
static unsigned int manual_fans = 0;
static time_t last_write_time = 0;
static time_t last_heartbeat = 0;
static uid_t allowed_uid = (uid_t)-1;
static volatile sig_atomic_t keep_running = 1;

static void log_line(const char *message) {
    time_t now = time(NULL);
    struct tm tm_now;
    localtime_r(&now, &tm_now);
    char stamp[32];
    strftime(stamp, sizeof(stamp), "%Y-%m-%d %H:%M:%S", &tm_now);
    fprintf(stderr, "%s %s\n", stamp, message);
}

static uint32_t fourcc(const char *key) {
    return ((uint32_t)(uint8_t)key[0] << 24)
        | ((uint32_t)(uint8_t)key[1] << 16)
        | ((uint32_t)(uint8_t)key[2] << 8)
        | (uint32_t)(uint8_t)key[3];
}

static int smc_key_info(uint32_t key, uint32_t *data_type, uint32_t *data_size) {
    SMCKeyData input;
    memset(&input, 0, sizeof(input));
    input.key = key;
    input.data8 = SMC_CMD_READ_KEYINFO;

    SMCKeyData info;
    memset(&info, 0, sizeof(info));
    size_t info_size = sizeof(info);
    kern_return_t kr = IOConnectCallStructMethod(
        smc_conn,
        KERNEL_INDEX_SMC,
        &input,
        sizeof(input),
        &info,
        &info_size
    );
    if (kr != KERN_SUCCESS || info.result != 0) {
        return 0;
    }

    if (data_size != NULL) {
        *data_size = info.keyInfo.dataSize;
    }
    if (data_type != NULL) {
        *data_type = info.keyInfo.dataType;
    }
    return 1;
}

static int smc_read(uint32_t key, SMCKeyData *out) {
    SMCKeyData info_input;
    memset(&info_input, 0, sizeof(info_input));
    info_input.key = key;
    info_input.data8 = SMC_CMD_READ_KEYINFO;

    SMCKeyData info;
    memset(&info, 0, sizeof(info));
    size_t info_size = sizeof(info);
    kern_return_t kr = IOConnectCallStructMethod(
        smc_conn,
        KERNEL_INDEX_SMC,
        &info_input,
        sizeof(info_input),
        &info,
        &info_size
    );
    if (kr != KERN_SUCCESS || info.result != 0) {
        return 0;
    }

    uint32_t data_size = info.keyInfo.dataSize;
    if (data_size == 0 || data_size > 32) {
        return 0;
    }

    SMCKeyData read_input;
    memset(&read_input, 0, sizeof(read_input));
    read_input.key = key;
    read_input.data8 = SMC_CMD_READ_BYTES;
    read_input.keyInfo.dataSize = data_size;

    SMCKeyData read_output;
    memset(&read_output, 0, sizeof(read_output));
    size_t read_size = sizeof(read_output);
    kr = IOConnectCallStructMethod(
        smc_conn,
        KERNEL_INDEX_SMC,
        &read_input,
        sizeof(read_input),
        &read_output,
        &read_size
    );
    if (kr != KERN_SUCCESS || read_output.result != 0) {
        return 0;
    }

    *out = read_output;
    return 1;
}

static int smc_write(uint32_t key, const uint8_t *data, uint32_t size) {
    if (size == 0 || size > 32) {
        return 0;
    }

    SMCKeyData input;
    memset(&input, 0, sizeof(input));
    input.key = key;
    input.data8 = SMC_CMD_WRITE_BYTES;
    input.keyInfo.dataSize = size;
    memcpy(input.bytes, data, size);

    SMCKeyData output;
    memset(&output, 0, sizeof(output));
    size_t output_size = sizeof(output);
    kern_return_t kr = IOConnectCallStructMethod(
        smc_conn,
        KERNEL_INDEX_SMC,
        &input,
        sizeof(input),
        &output,
        &output_size
    );
    return kr == KERN_SUCCESS && output.result == 0;
}

static int read_u8(uint32_t key, uint8_t *value) {
    SMCKeyData data;
    if (!smc_read(key, &data) || data.keyInfo.dataSize < 1) {
        return 0;
    }
    *value = data.bytes[0];
    return 1;
}

static int read_fpe2(uint32_t key, double *value) {
    SMCKeyData data;
    if (!smc_read(key, &data) || data.keyInfo.dataSize < 2) {
        return 0;
    }
    uint16_t raw = (uint16_t)(((uint16_t)data.bytes[0] << 8) | data.bytes[1]);
    *value = (double)raw / 4.0;
    return 1;
}

static void fan_key(char *buffer, size_t size, int index, const char *suffix) {
    snprintf(buffer, size, "F%d%s", index, suffix);
}

static int fan_count(void) {
    uint8_t value = 0;
    if (!read_u8(fourcc("FNum"), &value)) {
        return 0;
    }
    return value > 8 ? 8 : (int)value;
}

static int restore_auto(void) {
    int fans = fan_count();
    if (fans <= 0) {
        if (manual_fans == 0) {
            log_line("no fans detected; nothing to restore");
            return 1;
        }
        log_line("fan count unavailable; cannot verify restore");
        return 0;
    }

    int failures = 0;
    for (int index = 0; index < fans; index++) {
        char key[8];
        fan_key(key, sizeof(key), index, "Md");
        uint8_t value = 0;
        if (!smc_write(fourcc(key), &value, 1)) {
            failures++;
            continue;
        }

        uint8_t mode = 1;
        if (read_u8(fourcc(key), &mode) && mode == 0) {
            manual_fans &= ~(1u << index);
        } else {
            failures++;
        }
    }

    last_write_time = 0;
    if (failures == 0) {
        manual_fans = 0;
        log_line("fan mode restored to auto");
    } else {
        log_line("fan mode restore incomplete; will retry");
    }
    return failures == 0;
}

static int set_fan_mode(int index, int manual) {
    int fans = fan_count();
    if (index < 0 || index > 7 || fans <= 0 || index >= fans) {
        return 0;
    }

    char key[8];
    fan_key(key, sizeof(key), index, "Md");
    uint8_t value = manual ? 1 : 0;
    if (!smc_write(fourcc(key), &value, 1)) {
        return 0;
    }

    if (manual) {
        manual_fans |= (1u << index);
    } else {
        manual_fans &= ~(1u << index);
    }
    last_heartbeat = time(NULL);
    return 1;
}

static int set_fan_rpm(int index, int rpm) {
    int fans = fan_count();
    if (index < 0 || index > 7 || fans <= 0 || index >= fans) {
        return 0;
    }

    char key[8];
    double minimum = 0;
    double maximum = 0;

    fan_key(key, sizeof(key), index, "Mn");
    if (!read_fpe2(fourcc(key), &minimum)) {
        return 0;
    }

    fan_key(key, sizeof(key), index, "Mx");
    if (!read_fpe2(fourcc(key), &maximum)) {
        return 0;
    }

    if (maximum < minimum) {
        double swap = minimum;
        minimum = maximum;
        maximum = swap;
    }

    // Refuse obviously bogus limits instead of writing 0 RPM.
    if (maximum <= minimum || maximum < 500) {
        return 0;
    }

    // Keep the documented 5% margin inside the hardware range so a curve or
    // slider endpoint cannot pin the fan at the absolute hardware limit.
    double span = maximum - minimum;
    int low = (int)(minimum + span * 0.05 + 0.5);
    int high = (int)(maximum - span * 0.05 - 0.5);
    if (high <= low) {
        low = (int)(minimum + 0.5);
        high = (int)(maximum + 0.5);
    }
    if (rpm < low) rpm = low;
    if (rpm > high) rpm = high;

    // Hard helper-side write limit: at most one SETRPM per second, no matter
    // which local process is asking.
    time_t now = time(NULL);
    if (last_write_time != 0 && (now - last_write_time) < 1) {
        log_line("SETRPM rejected by rate limit");
        return -1;
    }

    // Refuse to write a target the SMC does not describe as fpe2. Writing
    // blindly into an flt/ui target would put garbage into the fan controller.
    fan_key(key, sizeof(key), index, "Tg");
    uint32_t target_type = 0;
    uint32_t target_size = 0;
    if (!smc_key_info(fourcc(key), &target_type, &target_size)
        || target_type != fourcc("fpe2")
        || target_size != 2) {
        log_line("fan target key is not fpe2; refusing to write");
        return 0;
    }

    if (!set_fan_mode(index, 1)) {
        return 0;
    }

    uint16_t raw = (uint16_t)(rpm * 4);
    uint8_t bytes[2] = {(uint8_t)(raw >> 8), (uint8_t)(raw & 0xFF)};
    if (!smc_write(fourcc(key), bytes, 2)) {
        set_fan_mode(index, 0);
        return 0;
    }

    manual_fans |= (1u << index);
    last_write_time = time(NULL);
    last_heartbeat = last_write_time;

    char audit[96];
    snprintf(
        audit,
        sizeof(audit),
        "SETRPM fan=%d rpm=%d (allowed %d-%d)",
        index,
        rpm,
        low,
        high
    );
    log_line(audit);
    return 1;
}

static void write_status(char *response, size_t capacity) {
    int fans = fan_count();
    size_t used = (size_t)snprintf(response, capacity, "OK fans=%d", fans);

    for (int index = 0; index < fans; index++) {
        char key[8];
        double rpm = 0;
        double minimum = 0;
        double maximum = 0;
        uint8_t mode = 0;

        fan_key(key, sizeof(key), index, "Ac");
        read_fpe2(fourcc(key), &rpm);

        fan_key(key, sizeof(key), index, "Mn");
        read_fpe2(fourcc(key), &minimum);

        fan_key(key, sizeof(key), index, "Mx");
        read_fpe2(fourcc(key), &maximum);

        fan_key(key, sizeof(key), index, "Md");
        read_u8(fourcc(key), &mode);

        int written = snprintf(
            response + used,
            capacity > used ? capacity - used : 0,
            " rpm%d=%.0f min%d=%.0f max%d=%.0f mode%d=%s",
            index,
            rpm,
            index,
            minimum,
            index,
            maximum,
            index,
            mode ? "manual" : "auto"
        );
        if (written < 0) {
            break;
        }
        used += (size_t)written;
        if (used >= capacity) {
            break;
        }
    }
}

static int parse_int(const char *text, int *value) {
    if (text == NULL || *text == '\0') {
        return 0;
    }
    char *end = NULL;
    long parsed = strtol(text, &end, 10);
    if (end == text || *end != '\0') {
        return 0;
    }
    *value = (int)parsed;
    return 1;
}

static void handle_command(char *line, char *response, size_t capacity) {
    line[strcspn(line, "\r\n")] = '\0';

    char *save = NULL;
    char *command = strtok_r(line, " ", &save);
    if (command == NULL) {
        snprintf(response, capacity, "ERR empty");
        return;
    }

    if (strcmp(command, "PING") == 0) {
        snprintf(response, capacity, "OK pong");
        return;
    }

    if (strcmp(command, "STATUS") == 0) {
        write_status(response, capacity);
        return;
    }

    if (strcmp(command, "HEARTBEAT") == 0) {
        last_heartbeat = time(NULL);
        snprintf(response, capacity, "OK");
        return;
    }

    if (strcmp(command, "AUTO") == 0) {
        if (!restore_auto()) {
            snprintf(response, capacity, "ERR auto");
            return;
        }
        snprintf(response, capacity, "OK auto");
        return;
    }

    if (strcmp(command, "QUIT") == 0) {
        restore_auto();
        snprintf(response, capacity, "OK quit");
        keep_running = 0;
        return;
    }

    if (strcmp(command, "SETMODE") == 0) {
        int index = 0;
        int mode = 0;
        char *index_text = strtok_r(NULL, " ", &save);
        char *mode_text = strtok_r(NULL, " ", &save);
        if (!parse_int(index_text, &index) || !parse_int(mode_text, &mode)) {
            snprintf(response, capacity, "ERR usage SETMODE <fan> <0|1>");
            return;
        }
        if (!set_fan_mode(index, mode != 0)) {
            snprintf(response, capacity, "ERR setmode %d", index);
            return;
        }
        write_status(response, capacity);
        return;
    }

    if (strcmp(command, "SETRPM") == 0) {
        int index = 0;
        int rpm = 0;
        char *index_text = strtok_r(NULL, " ", &save);
        char *rpm_text = strtok_r(NULL, " ", &save);
        if (!parse_int(index_text, &index) || !parse_int(rpm_text, &rpm)) {
            snprintf(response, capacity, "ERR usage SETRPM <fan> <rpm>");
            return;
        }
        int result = set_fan_rpm(index, rpm);
        if (result < 0) {
            snprintf(response, capacity, "ERR rate");
            return;
        }
        if (result == 0) {
            snprintf(response, capacity, "ERR setrpm %d", index);
            return;
        }
        write_status(response, capacity);
        return;
    }

    snprintf(response, capacity, "ERR unknown");
}

static void check_watchdog(void) {
    if (manual_fans != 0 && last_heartbeat > 0 &&
        (time(NULL) - last_heartbeat) > WATCHDOG_SECONDS) {
        log_line("watchdog expired; restoring auto");
        if (!restore_auto()) {
            // Do not log a failure every two seconds; wait another watchdog
            // period before retrying.
            last_heartbeat = time(NULL);
        }
    }
}

static void on_signal(int signal_number) {
    (void)signal_number;
    keep_running = 0;
}

static void load_allowed_uid(void) {
    FILE *file = fopen(UID_PATH, "r");
    if (file == NULL) {
        log_line("allowed-uid missing; every client will be rejected until reinstall");
        return;
    }
    unsigned long value = 0;
    if (fscanf(file, "%lu", &value) == 1) {
        allowed_uid = (uid_t)value;
    }
    fclose(file);
}

static int peer_allowed(int client) {
    uid_t uid = 0;
    gid_t gid = 0;
    if (getpeereid(client, &uid, &gid) != 0) {
        return 0;
    }
    // Fail closed: without the installer-written UID file there is no way to
    // distinguish this user from anyone else on the machine.
    if (allowed_uid == (uid_t)-1) {
        return 0;
    }
    return uid == allowed_uid;
}

/// Reads one newline-terminated command with a hard size limit. A client that
/// connects and stays silent must not stall fan control or the watchdog.
static ssize_t read_command_line(int client, char *buffer, size_t capacity) {
    size_t used = 0;
    int saw_newline = 0;

    while (used + 1 < capacity) {
        ssize_t count = read(client, buffer + used, capacity - 1 - used);
        if (count < 0) {
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        if (count == 0) {
            break;
        }
        used += (size_t)count;
        if (memchr(buffer, '\n', used) != NULL) {
            saw_newline = 1;
            break;
        }
    }

    buffer[used] = '\0';
    if (!saw_newline) {
        return used > 0 ? -2 : -1;
    }
    return (ssize_t)used;
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);
    signal(SIGHUP, on_signal);

    log_line("pulse helper starting");
    load_allowed_uid();

    io_service_t service = IOServiceGetMatchingService(
        kIOMainPortDefault,
        IOServiceMatching("AppleSMC")
    );
    if (service == 0) {
        log_line("AppleSMC service unavailable");
        return 1;
    }

    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &smc_conn);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS || smc_conn == 0) {
        log_line("unable to open AppleSMC user client");
        return 1;
    }

    // A previous crash may have left a fan in manual mode.
    restore_auto();

    int server = socket(AF_UNIX, SOCK_STREAM, 0);
    if (server < 0) {
        log_line("socket() failed");
        return 1;
    }

    unlink(SOCKET_PATH);
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    strncpy(address.sun_path, SOCKET_PATH, sizeof(address.sun_path) - 1);

    if (bind(server, (struct sockaddr *)&address, sizeof(address)) != 0) {
        log_line("bind() failed");
        close(server);
        return 1;
    }
    // Only the installer's user may connect; getpeereid remains the real
    // authorization check, this just removes the world-writable surface.
    if (allowed_uid != (uid_t)-1 && chown(SOCKET_PATH, allowed_uid, (gid_t)-1) != 0) {
        log_line("chown socket failed");
    }
    if (chmod(SOCKET_PATH, 0600) != 0) {
        log_line("chmod socket failed");
    }

    if (listen(server, 8) != 0) {
        log_line("listen() failed");
        close(server);
        unlink(SOCKET_PATH);
        return 1;
    }

    log_line("listening");

    while (keep_running) {
        fd_set read_set;
        FD_ZERO(&read_set);
        FD_SET(server, &read_set);

        // 5 s keeps watchdog granularity fine while staying under the energy
        // budget (12 wakeups/min from the daemon instead of 30).
        struct timeval timeout;
        timeout.tv_sec = 5;
        timeout.tv_usec = 0;

        int ready = select(server + 1, &read_set, NULL, NULL, &timeout);
        if (ready < 0) {
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        if (ready == 0) {
            check_watchdog();
            continue;
        }

        int client = accept(server, NULL, NULL);
        if (client < 0) {
            continue;
        }

        if (!peer_allowed(client)) {
            const char *message = "ERR unauthorized\n";
            write(client, message, strlen(message));
            close(client);
            continue;
        }

        struct timeval client_timeout;
        client_timeout.tv_sec = 1;
        client_timeout.tv_usec = 0;
        setsockopt(
            client,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &client_timeout,
            (socklen_t)sizeof(client_timeout)
        );

        char line[256];
        ssize_t count = read_command_line(client, line, sizeof(line));
        if (count == -2) {
            const char *message = "ERR incomplete\n";
            write(client, message, strlen(message));
        } else if (count > 0) {
            char response[1024];
            response[0] = '\0';
            handle_command(line, response, sizeof(response));
            write(client, response, strlen(response));
            write(client, "\n", 1);
        }
        close(client);
        check_watchdog();
    }

    restore_auto();
    close(server);
    unlink(SOCKET_PATH);
    if (smc_conn != 0) {
        IOServiceClose(smc_conn);
    }
    log_line("pulse helper stopped");
    return 0;
}
