#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
char *alpine_import(const uint8_t *,size_t,bool);
char *alpine_url(const char *,bool);
void alpine_free(char *);
void alpine_art(uint32_t *,size_t);
char *alpine_text(const uint8_t *,size_t);
