// Runs inside the finished image and checks the restrictions from the inside.
// usage: probe [HOST]    with HOST, also checks DNS (and TLS in the openssl variant)
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#ifdef WITH_OPENSSL
#include <openssl/err.h>
#include <openssl/ssl.h>
#endif
#ifdef WITH_LIBPQ
#include <libpq-fe.h>
#endif

static int failures;

static void check(int ok, const char *what) {
    printf("%s - %s\n", ok ? "ok" : "FAIL", what);
    failures += !ok;
}

// The value of a field in /proc/self/status, or "" if it is absent.
static const char *status(const char *field) {
    static char line[256];
    FILE *f = fopen("/proc/self/status", "r");
    size_t n = strlen(field);
    while (f && fgets(line, sizeof line, f)) {
        if (strncmp(line, field, n) == 0 && line[n] == ':') {
            fclose(f);
            line[strcspn(line, "\n")] = 0;
            return line + n + 1 + strspn(line + n + 1, "\t ");
        }
    }
    if (f) fclose(f);
    return "";
}

static int is_zero_hex(const char *s) { return *s && strspn(s, "0") == strlen(s); }

static int cannot_write(const char *path) {
    int fd = open(path, O_WRONLY | O_CREAT, 0600);
    if (fd >= 0) close(fd);
    return fd < 0;
}

static void check_tmp(void) {
    int fd = open("/tmp/script", O_WRONLY | O_CREAT | O_EXCL, 0700);
    check(fd >= 0, "/tmp is writable");
    if (fd < 0) return;
    check(write(fd, "#!/app/probe\n", 13) == 13, "/tmp accepts data");
    close(fd);
    char *argv[] = {"/tmp/script", NULL};
    execv(argv[0], argv);
    check(errno == EACCES, "/tmp does not allow execution");
    unlink("/tmp/script");
}

static void check_host(const char *host) {
    struct addrinfo hints = {.ai_socktype = SOCK_STREAM}, *res = NULL;
    check(getaddrinfo(host, "443", &hints, &res) == 0, "DNS resolves");
    if (res) freeaddrinfo(res);
#ifdef WITH_OPENSSL
    char target[256];
    snprintf(target, sizeof target, "%s:443", host);
    SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());
    SSL_CTX_set_default_verify_paths(ctx);
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER, NULL);
    BIO *bio = BIO_new_ssl_connect(ctx);
    SSL *ssl = NULL;
    BIO_get_ssl(bio, &ssl);
    SSL_set_tlsext_host_name(ssl, host);
    X509_VERIFY_PARAM_set1_host(SSL_get0_param(ssl), host, 0);
    BIO_set_conn_hostname(bio, target);
    int ok = BIO_do_connect(bio) == 1 && SSL_get_verify_result(ssl) == X509_V_OK;
    if (!ok) ERR_print_errors_fp(stdout);
    check(ok, "TLS connects and verifies the certificate");
    BIO_free_all(bio);
    SSL_CTX_free(ctx);
#endif
}

int main(int argc, char **argv) {
    struct passwd *pw = getpwuid(getuid());
    check(getuid() == 10001 && getgid() == 10001, "runs as 10001:10001");
    check(getgroups(0, NULL) <= 1, "has no extra groups");
    check(pw && strcmp(pw->pw_name, "app") == 0, "the user has a passwd entry");
    check(is_zero_hex(status("CapEff")), "no effective capabilities");
    check(is_zero_hex(status("CapPrm")), "no permitted capabilities");
    check(is_zero_hex(status("CapBnd")), "no bounding capabilities");
    check(strcmp(status("NoNewPrivs"), "1") == 0, "no-new-privileges is set");
    check(strcmp(status("Seccomp"), "2") == 0, "a seccomp filter is active");
    check(setuid(0) != 0, "cannot become root");
    check(cannot_write("/probe") && cannot_write("/app/probe") && cannot_write("/etc/passwd"),
          "the root filesystem is not writable");
    check(cannot_write("/dev/shm/probe"), "/dev/shm is not writable");
    check(access("/bin/sh", F_OK) != 0 && access("/bin/bash", F_OK) != 0, "there is no shell");
    check(access("/usr/bin/apt", F_OK) != 0 && access("/usr/bin/dpkg", F_OK) != 0,
          "there is no package manager");

    // 2026-07-01T00:00:00Z is 20:00 the day before in New York.
    time_t summer = 1782864000;
    setenv("TZ", "America/New_York", 1);
    tzset();
    check(localtime(&summer)->tm_hour == 20, "time zones work");

    struct stat st;
    const char *bundle = getenv("SSL_CERT_FILE");
    check(bundle && stat(bundle, &st) == 0 && st.st_size > 100000, "the CA bundle is present");
#ifdef WITH_LIBPQ
    PGconn *conn = PQconnectdb("host=127.0.0.1 port=1 connect_timeout=1");
    check(PQstatus(conn) == CONNECTION_BAD && strstr(PQerrorMessage(conn), "refused"),
          "libpq loads and tries to connect");
    PQfinish(conn);
#endif
    check_tmp();
    if (argc > 1) check_host(argv[1]);
    return failures ? 1 : 0;
}
