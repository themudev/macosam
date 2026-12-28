//
//  ObjCCatch.h
//  macOSAudioMixer
//
//  AVFoundation raises Objective-C exceptions (invalid formats, nodes not attached, device vanishing)
//  that Swift cannot catch. This shim converts them into NSError so one bad device can't crash the app.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `block`. Returns nil on success, or an NSError if it raised an NSException.
NSError * _Nullable ObjCTry(NS_NOESCAPE void (^block)(void));

NS_ASSUME_NONNULL_END
