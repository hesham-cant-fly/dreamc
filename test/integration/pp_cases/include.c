// #include from the directory of the file, macros in both directions.
#define HEADER "inc/guarded.h"
#include HEADER
#include "inc/guarded.h"
#include "inc/version.h"
int v = VERSION;

#if 0
#include "no/such/file.h"
#endif

#include <not_found.h>
#include "inc/broken.h"
int after;
