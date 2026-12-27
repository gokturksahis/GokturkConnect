#include <stdint.h>
// Swift's Clang importer generates the Swift binding during compilation.
void gc_command(const char *_Nonnull input, void (*_Nonnull callback)(const char *_Nonnull));
typedef void (*GCFrame)(const char *_Nonnull peer, uint32_t session, uint32_t kind, uint32_t arg, const uint8_t *_Nonnull data, uintptr_t count);
void gc_frames(GCFrame _Nonnull callback);
void gc_png(const char *_Nonnull peer, const uint8_t *_Nonnull data, uintptr_t count);
