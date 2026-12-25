#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
char *alpine_import(const uint8_t *,size_t,bool);
char *alpine_url(const char *,bool);
void alpine_free(char *);
void alpine_art(uint32_t *,size_t);
char *alpine_text(const uint8_t *,size_t);
#import <WebKit/WebKit.h>
static inline void AlpineFill(WKWebView * _Nonnull view, NSString * _Nonnull script, NSDictionary<NSString *, id> * _Nonnull args, void (^ _Nonnull completion)(BOOL)) {
    [view callAsyncJavaScript:script arguments:args inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id value, NSError *error) {
        completion(!error && [value isKindOfClass:NSNumber.class] && [value boolValue]);
    }];
}
