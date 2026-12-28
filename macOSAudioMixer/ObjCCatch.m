//
//  ObjCCatch.m
//  macOSAudioMixer
//

#import "ObjCCatch.h"

NSError * _Nullable ObjCTry(NS_NOESCAPE void (^block)(void)) {
    @try {
        block();
        return nil;
    } @catch (NSException *exception) {
        NSString *reason = exception.reason ?: exception.name;
        return [NSError errorWithDomain:@"ObjCException"
                                   code:-1
                               userInfo:@{NSLocalizedDescriptionKey: reason}];
    }
}
