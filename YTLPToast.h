#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Shows a short toast at the bottom of the screen. Unlike YouTube's own HUD (which uses the inverted
// palette: light toast in dark mode and the other way round) its colors follow the current
// light/dark appearance. Safe to call from any thread. Falls back to YouTube's HUD when there is
// no window to attach to.
void YTLPShowToast(NSString *text);

#ifdef __cplusplus
}
#endif
