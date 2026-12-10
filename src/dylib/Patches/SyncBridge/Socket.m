#import "SyncBridge.h"
#import <Security/Security.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

static const NSUInteger DPBridgeInputLimit = 64 * 1024, DPBridgeOutputLimit = 16 * 1024 * 1024;
static const NSUInteger DPBridgeClientLimit = 16;

typedef NS_ENUM(NSUInteger, DPBridgeClientPhase) {
    DPBridgeClientReading, DPBridgeClientProcessing, DPBridgeClientProcessingAtEOF, DPBridgeClientDraining, DPBridgeClientClosed,
};

@interface DPBridgeClient : NSObject
@property(nonatomic, strong) dispatch_io_t channel;
@property(nonatomic, strong) NSMutableData *input;
@property(nonatomic) NSUInteger pendingBytes;
@property(nonatomic) DPBridgeClientPhase phase;
@property(nonatomic) NSObject *currentRequest;
@property(nonatomic) BOOL trusted;
@end

@implementation DPBridgeClient
@end

NSString *const DPBridgeTrustedKey = @"DPBridgeTrusted";

static NSString *const DPBridgeTrustedRequirement =
    @"identifier \"com.thomplth.dia-search.agent\" and anchor apple generic and certificate leaf[subject.OU] = \"G3BV7DB653\"";

static BOOL DPBridgePeerIsTrusted(int fd) {
    audit_token_t token;
    socklen_t length = sizeof token;
    if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) != 0) return NO;
    NSData *tokenData = [NSData dataWithBytes:&token length:sizeof token];
    SecCodeRef code = NULL;
    SecRequirementRef requirement = NULL;
    BOOL trusted = SecCodeCopyGuestWithAttributes(NULL, (__bridge CFDictionaryRef)@{(__bridge NSString *)kSecGuestAttributeAudit: tokenData},
                                                  kSecCSDefaultFlags, &code) == errSecSuccess
        && SecRequirementCreateWithString((__bridge CFStringRef)DPBridgeTrustedRequirement, kSecCSDefaultFlags, &requirement) == errSecSuccess
        && SecCodeCheckValidity(code, kSecCSDefaultFlags, requirement) == errSecSuccess;
    if (code) CFRelease(code);
    if (requirement) CFRelease(requirement);
    return trusted;
}

static dispatch_queue_t DPBridgeQueue;
static dispatch_source_t DPBridgeListener;
static NSMutableSet<DPBridgeClient *> *DPBridgeClients;
static NSString *DPBridgeSocketPath;
static struct stat DPBridgeSocketIdentity;
static DPBridgeRequest DPBridgeHandleRequest;
static void (^DPBridgeCountChanged)(NSUInteger);

static void DPBridgeDrop(DPBridgeClient *client) {
    if (client.phase == DPBridgeClientClosed) return;
    client.phase = DPBridgeClientClosed;
    client.currentRequest = nil;
    [DPBridgeClients removeObject:client];
    dispatch_io_close(client.channel, DISPATCH_IO_STOP);
    client.channel = nil;
    DPBridgeCountChanged(DPBridgeClients.count);
}

static void DPBridgeDropIfFinished(DPBridgeClient *client) {
    if (client.phase == DPBridgeClientDraining && !client.pendingBytes && !client.input.length) DPBridgeDrop(client);
}

static void DPBridgeWrite(DPBridgeClient *client, NSDictionary *frame) {
    NSMutableData *data = [[NSJSONSerialization dataWithJSONObject:frame options:0 error:nil] mutableCopy];
    [data appendBytes:"\n" length:1];
    if (!data || data.length > DPBridgeOutputLimit - client.pendingBytes) return DPBridgeDrop(client);
    NSUInteger size = data.length;
    client.pendingBytes += size;
    dispatch_data_t bytes = dispatch_data_create(data.bytes, size, DPBridgeQueue, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    dispatch_io_write(client.channel, 0, bytes, DPBridgeQueue, ^(bool done, dispatch_data_t remaining, int error) {
        if (error) return DPBridgeDrop(client);
        if (!done) return;
        client.pendingBytes -= size;
        DPBridgeDropIfFinished(client);
    });
}

static void DPBridgeReadRequest(DPBridgeClient *client) {
    BOOL draining = client.phase == DPBridgeClientDraining;
    if (!draining && client.phase != DPBridgeClientReading) return;
    NSRange lineEnd = [client.input rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, client.input.length)];
    if (lineEnd.location == NSNotFound) {
        if (draining) client.input.length = 0;
        return DPBridgeDropIfFinished(client);
    }
    NSData *line = [client.input subdataWithRange:NSMakeRange(0, lineEnd.location)];
    [client.input replaceBytesInRange:NSMakeRange(0, lineEnd.location + 1) withBytes:NULL length:0];
    id request = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
    if (![request isKindOfClass:NSDictionary.class] || ![request[@"id"] isKindOfClass:NSString.class]) return DPBridgeDrop(client);
    client.phase = draining ? DPBridgeClientProcessingAtEOF : DPBridgeClientProcessing;
    NSObject *requestIdentity = [NSObject new];
    client.currentRequest = requestIdentity;
    NSMutableDictionary *stamped = [request mutableCopy];
    stamped[DPBridgeTrustedKey] = @(client.trusted);
    DPBridgeHandleRequest(stamped, ^(NSDictionary *response) {
        dispatch_async(DPBridgeQueue, ^{
            if (client.currentRequest != requestIdentity) return;
            DPBridgeWrite(client, response);
            if (client.phase == DPBridgeClientClosed) return;
            client.currentRequest = nil;
            client.phase = client.phase == DPBridgeClientProcessingAtEOF ? DPBridgeClientDraining : DPBridgeClientReading;
            DPBridgeReadRequest(client);
        });
    });
}

static void DPBridgeAcceptClients(int listener) {
    for (NSUInteger accepted = 0; accepted < DPBridgeClientLimit; accepted++) {
        int fd = accept(listener, NULL, NULL);
        if (fd < 0) return;
        uid_t uid;
        gid_t gid;
        if (DPBridgeClients.count >= DPBridgeClientLimit || getpeereid(fd, &uid, &gid) || uid != getuid() ||
            fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &(int){1}, sizeof(int))) {
            close(fd);
            continue;
        }
        DPBridgeClient *client = [DPBridgeClient new];
        client.input = [NSMutableData new];
        client.trusted = DPBridgePeerIsTrusted(fd);
        client.channel = dispatch_io_create(DISPATCH_IO_STREAM, fd, DPBridgeQueue, ^(int error) { close(fd); });
        [DPBridgeClients addObject:client];
        DPBridgeCountChanged(DPBridgeClients.count);
        dispatch_io_set_low_water(client.channel, 1);
        dispatch_io_read(client.channel, 0, SIZE_MAX, DPBridgeQueue, ^(bool done, dispatch_data_t data, int error) {
            if (client.phase == DPBridgeClientClosed) return;
            size_t size = data ? dispatch_data_get_size(data) : 0;
            if (error || size > DPBridgeInputLimit - client.input.length) return DPBridgeDrop(client);
            if (done) {
                client.phase = client.phase == DPBridgeClientProcessing ? DPBridgeClientProcessingAtEOF : DPBridgeClientDraining;
            }
            if (size) {
                dispatch_data_apply(data, ^bool(dispatch_data_t region, size_t offset, const void *buffer, size_t length) {
                    [client.input appendBytes:buffer length:length];
                    return true;
                });
            }
            DPBridgeReadRequest(client);
        });
    }
}

static BOOL DPBridgeClearStaleSocket(const struct sockaddr_un *address) {
    struct stat file;
    if (lstat(address->sun_path, &file)) return errno == ENOENT;
    if (!S_ISSOCK(file.st_mode) || file.st_uid != getuid()) return NO;
    int probe = socket(AF_UNIX, SOCK_STREAM, 0);
    if (probe < 0) return NO;
    BOOL stale = !fcntl(probe, F_SETFL, O_NONBLOCK) && connect(probe, (const struct sockaddr *)address, address->sun_len) < 0 && errno == ECONNREFUSED;
    close(probe);
    struct stat current;
    return stale && !lstat(address->sun_path, &current) && file.st_dev == current.st_dev && file.st_ino == current.st_ino && !unlink(address->sun_path);
}

static int DPBridgeBind(NSString *path) {
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    if (strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof address.sun_path) >= sizeof address.sun_path) return -1;
    address.sun_len = SUN_LEN(&address);
    if (![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES
                                                attributes:@{NSFilePosixPermissions: @0700} error:nil] || !DPBridgeClearStaleSocket(&address)) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    BOOL bound = !fcntl(fd, F_SETFD, FD_CLOEXEC) && !fcntl(fd, F_SETFL, O_NONBLOCK) && !bind(fd, (struct sockaddr *)&address, address.sun_len);
    if (bound && !chmod(address.sun_path, 0600) && !lstat(address.sun_path, &DPBridgeSocketIdentity) && !listen(fd, (int)DPBridgeClientLimit)) return fd;
    if (bound) unlink(address.sun_path);
    close(fd);
    return -1;
}

BOOL DPBridgeListen(NSString *path, DPBridgeRequest request, void (^clientCountChanged)(NSUInteger)) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ DPBridgeQueue = dispatch_queue_create("com.diapatches.sync-bridge", DISPATCH_QUEUE_SERIAL); });
    __block BOOL started = YES;
    dispatch_sync(DPBridgeQueue, ^{
        if (DPBridgeListener) return;
        int fd = DPBridgeBind(path);
        if (fd < 0) { started = NO; return; }
        DPBridgeSocketPath = [path copy];
        DPBridgeClients = [NSMutableSet new];
        DPBridgeHandleRequest = [request copy];
        DPBridgeCountChanged = [clientCountChanged copy];
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, DPBridgeQueue);
        DPBridgeListener = source;
        dispatch_source_set_event_handler(source, ^{ if (DPBridgeListener == source) DPBridgeAcceptClients(fd); });
        dispatch_source_set_cancel_handler(source, ^{ close(fd); });
        dispatch_activate(source);
    });
    return started;
}

void DPBridgeStop(void) {
    if (!DPBridgeQueue) return;
    dispatch_sync(DPBridgeQueue, ^{
        if (!DPBridgeListener) return;
        const char *path = DPBridgeSocketPath.fileSystemRepresentation;
        struct stat file;
        if (!lstat(path, &file) && file.st_dev == DPBridgeSocketIdentity.st_dev && file.st_ino == DPBridgeSocketIdentity.st_ino) unlink(path);
        dispatch_source_cancel(DPBridgeListener);
        DPBridgeListener = nil;
        for (DPBridgeClient *client in DPBridgeClients.allObjects) DPBridgeDrop(client);
        DPBridgeHandleRequest = nil;
        DPBridgeCountChanged = nil;
        DPBridgeSocketPath = nil;
    });
}

void DPBridgeSendChanged(void) {
    dispatch_async(DPBridgeQueue, ^{
        for (DPBridgeClient *client in DPBridgeClients.allObjects) DPBridgeWrite(client, @{@"type": @"event", @"event": @"changed"});
    });
}
