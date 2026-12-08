// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

#import "ExceptionNote.h"

#import <dlfcn.h>
#import <objc/objc-exception.h>
#import <pthread.h>

static const NSUInteger maxFrames = 40;
static const NSUInteger maxReason = 500;

static objc_exception_preprocessor previousPreprocessor;
static NSString *notePath;
static BOOL writing = NO;
static NSArray<NSNumber *> *lastStack;
static NSTimeInterval lastWritten;

/// "AppKit  -[NSPopover show] + 52", as `CrashReportParser.frameLine` writes one. Swift names
/// stay mangled: `xcrun swift-demangle` reads them.
static NSString *frameLine(uintptr_t address) {
    Dl_info info;
    if (!dladdr((const void *)address, &info) || !info.dli_fname) return @"???";
    NSString *image = @(info.dli_fname).lastPathComponent;
    if (!info.dli_sname) {
        return [NSString stringWithFormat:@"%@  +0x%lx", image, address - (uintptr_t)info.dli_fbase];
    }
    return [NSString stringWithFormat:@"%@  %s + %lu", image, info.dli_sname, address - (uintptr_t)info.dli_saddr];
}

NSString *ExceptionNoteText(NSException *exception, NSDate *date) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSSS Z"; // as macOS writes it in a crash log

    NSString *reason = exception.reason ?: @"";
    if (reason.length > maxReason) {
        // Back to the start of a character, so an emoji isn't cut in half.
        reason = [reason substringToIndex:[reason rangeOfComposedCharacterSequenceAtIndex:maxReason].location];
    }
    reason = [[reason componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
        componentsJoinedByString:@" "];

    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObjects:
        [formatter stringFromDate:date],
        [NSString stringWithFormat:@"%@: %@", exception.name, reason], nil];
    for (NSNumber *address in exception.callStackReturnAddresses) {
        if (lines.count == maxFrames + 2) break;
        [lines addObject:frameLine(address.unsignedLongValue)];
    }
    return [lines componentsJoinedByString:@"\n"];
}

/// Skips a repeat from the same place within a second: an exception raised on every frame
/// would otherwise rewrite the file every frame.
static void writeNote(NSException *exception) {
    NSArray<NSNumber *> *stack = exception.callStackReturnAddresses;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (lastStack && now - lastWritten < 1 && [stack isEqualToArray:lastStack]) return;
    lastStack = [stack copy];
    lastWritten = now;
    [ExceptionNoteText(exception, [NSDate date]) writeToFile:notePath atomically:YES
                                                   encoding:NSUTF8StringEncoding error:NULL];
}

static id noteException(id thrown) {
    // Foundation's own, which fills in the call stack.
    id exception = previousPreprocessor ? previousPreprocessor(thrown) : thrown;
    // The main thread only: the main-actor checks read that thread's record, and it needs no
    // lock. `writing` stops an exception raised in here from coming back round.
    if (pthread_main_np() && !writing) {
        writing = YES;
        @autoreleasepool {
            @try {
                if ([exception isKindOfClass:NSException.class]) writeNote(exception);
            } @catch (id ignored) {
            }
        }
        writing = NO;
    }
    return exception;
}

void ExceptionNoteInstall(NSString *path) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        notePath = [path copy];
        previousPreprocessor = objc_setExceptionPreprocessor(noteException);
    });
}
