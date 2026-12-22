#ifndef NULL_PRIVACY_H
#define NULL_PRIVACY_H
#include <stdint.h>
char *null_prepare(const char *input);
uint8_t null_allowed(const char *input);
char *null_ios_rules(void);
void null_free(char *ptr);
typedef struct NullTabs NullTabs;
char *null_relay_endpoint(const char *input);
char *null_omnibox(const char *input);
NullTabs *null_tabs_new(void);
void null_tabs_free(NullTabs *deck);
uint32_t null_tabs_active(const NullTabs *deck);
uint32_t null_tabs_count(const NullTabs *deck);
uint32_t null_tabs_id(const NullTabs *deck, uint32_t index);
uint32_t null_tabs_add(NullTabs *deck);
uint8_t null_tabs_select(NullTabs *deck, uint32_t id);
uint32_t null_tabs_close(NullTabs *deck, uint32_t id);
char *null_tabs_url(const NullTabs *deck, uint32_t id);
char *null_tabs_title(const NullTabs *deck, uint32_t id);
uint8_t null_tabs_set(NullTabs *deck, uint32_t id, const char *url, const char *title);
uint8_t null_tor_start(const char *root);
int32_t null_tor_status(void);
void null_tor_stop(void);
#endif
