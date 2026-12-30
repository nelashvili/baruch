// What core/build.sh made.

#ifdef __ANDROID__

#if __has_include("../../../build/android/baruch_core.h")
#include "../../../build/android/baruch_core.h"
#else
#error "The Blood core isn't built yet: run core/build.sh android"
#endif

#else

#if __has_include("../../../build/mac/baruch_core.h")
#include "../../../build/mac/baruch_core.h"
#else
#error "The Blood core isn't built yet: run core/build.sh mac"
#endif

#endif
