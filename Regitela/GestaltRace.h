#ifndef GestaltRace_h
#define GestaltRace_h

#import <Foundation/Foundation.h>

// iOS 27.3+: gets a read-write extension for the MobileGestalt cache's Library/Caches.
// Needs hotd0g write access to /private/var/mobile/Containers/Shared/AppGroup first.
// Returns the consumed extension handle, or a negative value.
int64_t gestalt_race(NSString * _Nonnull group);

#endif /* GestaltRace_h */
