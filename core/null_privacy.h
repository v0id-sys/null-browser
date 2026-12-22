#ifndef NULL_PRIVACY_H
#define NULL_PRIVACY_H
#include <stdint.h>
char *null_prepare(const char *input);
uint8_t null_allowed(const char *input);
char *null_ios_rules(void);
void null_free(char *ptr);
#endif
