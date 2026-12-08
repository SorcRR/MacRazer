// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Writes a note to `path` each time an Objective-C exception is thrown on the main thread,
/// replacing the one before. A repeat from the same place within a second is skipped. Call
/// once, at launch; later calls do nothing.
///
/// AppKit swallows most exceptions and carries on. One that unwound through a Swift task
/// leaves the Swift runtime's record of the current executor pointing at a dead stack frame,
/// and the next main-actor check crashes, in code that did nothing wrong
/// (swiftlang/swift#89197). The crash log then says nothing about the exception, so this does.
///
/// In Objective-C because it runs inside the throw, and must catch anything it raises itself.
void ExceptionNoteInstall(NSString *path);

/// The note for one exception: a line with the time, a line with the name and reason, then
/// the stack, a frame a line, innermost first. `ExceptionNote` in the app reads it back.
NSString *ExceptionNoteText(NSException *exception, NSDate *date);

NS_ASSUME_NONNULL_END
