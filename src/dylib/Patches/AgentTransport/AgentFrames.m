#import "AgentSocket.h"
#import "AgentWriter.h"
#include <sys/socket.h>

typedef NS_ENUM(NSUInteger, DPAgentFramePhase) { DPAgentBetweenFrames, DPAgentBufferingFrame, DPAgentPassingFrame };

NSUInteger DPAgentFrameLimit = 4 * 1024 * 1024;

// Filters see the frame only for the call, as it is reused for the next one.
static NSData *DPFilterFrame(NSArray *filters, NSData *frame, DPAgentReply reply) {
    NSData *output = frame;
    for (DPAgentFilter filter in filters) {
        NSData *next;
        @try { next = filter(output, reply); } @catch (NSException *exception) { return frame; }
        if (!(output = next)) return nil;
    }
    return output;
}

// A frame is decided at its first byte, so a filter registered mid-stream never sees half a frame.
static void DPForwardAgent(int source, DPAgentWriter *destination, DPAgentWriter *sender, BOOL requests) {
    NSMutableData *line = [NSMutableData new];
    DPAgentReply reply = ^(NSDictionary *message) {
        if (![NSJSONSerialization isValidJSONObject:message]) return;
        NSMutableData *frame = [[NSJSONSerialization dataWithJSONObject:message options:0 error:nil] mutableCopy];
        if (!frame) return;
        [frame appendBytes:"\n" length:1];
        [sender write:frame.bytes length:frame.length];
    };
    NSArray *filters = nil;
    DPAgentFramePhase phase = DPAgentBetweenFrames;
    char bytes[32768];
    for (;;) @autoreleasepool {
        ssize_t got = read(source, bytes, sizeof bytes);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) break;
        for (const char *part = bytes, *end = bytes + got; part < end;) {
            const char *newline = memchr(part, '\n', end - part);
            const char *stop = newline ? newline + 1 : end;
            if (phase == DPAgentBetweenFrames) {
                filters = DPAgentFilterCount(requests) ? DPAgentFilters(requests) : @[];
                phase = filters.count ? DPAgentBufferingFrame : DPAgentPassingFrame;
            }
            if (phase == DPAgentBufferingFrame && line.length + (NSUInteger)(stop - part) > DPAgentFrameLimit) {
                if (line.length && ![destination write:line.bytes length:line.length]) return;
                if (line.length > 65536) line = [NSMutableData new];
                else line.length = 0;
                phase = DPAgentPassingFrame;
            }
            if (phase == DPAgentPassingFrame) {
                if (![destination write:part length:stop - part]) return;
            } else {
                [line appendBytes:part length:newline ? newline - part : stop - part];
                if (newline) {
                    NSData *output = DPFilterFrame(filters, line, reply);
                    if (output) {
                        NSMutableData *frame = output == line ? line : [output mutableCopy];
                        [frame appendBytes:"\n" length:1];
                        if (![destination write:frame.bytes length:frame.length]) return;
                    }
                }
            }
            if (newline) {
                phase = DPAgentBetweenFrames;
                filters = nil;
                if (line.length > 65536) line = [NSMutableData new];
                else line.length = 0;
            }
            part = stop;
        }
    }
    if (phase == DPAgentBufferingFrame && line.length) [destination write:line.bytes length:line.length];
}

void DPRelayAgentConnection(int client, int backend) {
    DPAgentWriter *toClient = [[DPAgentWriter alloc] initWithFD:client];
    DPAgentWriter *toAgent = [[DPAgentWriter alloc] initWithFD:backend];
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        DPForwardAgent(backend, toClient, toAgent, NO);
        shutdown(client, SHUT_RDWR);
        shutdown(backend, SHUT_RDWR);
    });
    DPForwardAgent(client, toAgent, toClient, YES);
    shutdown(client, SHUT_RDWR);
    shutdown(backend, SHUT_RDWR);
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    [toClient invalidate];
    [toAgent invalidate];
}
