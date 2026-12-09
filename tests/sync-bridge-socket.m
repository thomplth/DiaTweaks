#import "Patches/SyncBridge/SyncBridge.h"
#include <sys/socket.h>
#include <sys/un.h>

static int failures;
static void expect(BOOL ok, NSString *what) {
    if (ok) return;
    failures++;
    printf("FAIL %s\n", what.UTF8String);
}

static int connectTo(NSString *path) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof address.sun_path);
    if (connect(fd, (struct sockaddr *)&address, sizeof address) != 0) return -1;
    struct timeval timeout = {.tv_sec = 3};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
    return fd;
}

static NSString *readAll(int fd) {
    NSMutableData *data = [NSMutableData new];
    char buffer[4096];
    for (ssize_t got; (got = read(fd, buffer, sizeof buffer)) > 0;) [data appendBytes:buffer length:(NSUInteger)got];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

int main(void) {
    @autoreleasepool {
        NSString *path = [NSString stringWithFormat:@"/tmp/dp-bridge-%d.sock", getpid()];
        __block NSUInteger clients = 0;
        BOOL listening = DPBridgeListen(path, ^(NSDictionary *request, DPBridgeReply reply) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_global_queue(0, 0), ^{
                NSDictionary *response = @{@"type": @"response", @"id": request[@"id"], @"ok": @YES};
                reply(response);
                if ([request[@"id"] isEqual:@"3"]) reply(response);
            });
        }, ^(NSUInteger count) { clients = count; });
        expect(listening, @"the bridge listens on a fresh socket path");

        int fd = connectTo(path);
        const char *request = "{\"id\":\"1\",\"method\":\"ping\"}\n";
        write(fd, request, strlen(request));
        shutdown(fd, SHUT_WR);
        NSString *answer = readAll(fd);
        expect([answer containsString:@"\"id\":\"1\""] && [answer hasSuffix:@"\n"], @"a client that half-closes after its request still gets the response");
        expect(clients == 0, @"the bridge drops a half-closed client once its response is written");
        close(fd);

        fd = connectTo(path);
        const char *repeated = "{\"id\":\"3\",\"method\":\"ping\"}\n";
        write(fd, repeated, strlen(repeated));
        shutdown(fd, SHUT_WR);
        NSString *single = readAll(fd);
        expect([single componentsSeparatedByString:@"\n"].count == 2, @"each request gets only one response even if its completion runs twice");
        close(fd);

        fd = connectTo(path);
        const char *partial = "{\"id\":\"2\"";
        write(fd, partial, strlen(partial));
        shutdown(fd, SHUT_WR);
        expect(readAll(fd).length == 0 && clients == 0, @"a client that half-closes mid-request is dropped without an answer");
        close(fd);

        DPBridgeStop();
    }
    if (!failures) printf("all sync bridge socket checks passed\n");
    return failures ? 1 : 0;
}
