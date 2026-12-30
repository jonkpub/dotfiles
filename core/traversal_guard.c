#ifdef __APPLE__
#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE
#endif
#endif
#include "traversal_guard.h"
int workspace_traversal_enable(void) { return workspace_traversal_enable_impl(); }
int workspace_traversal_readback(void) { return workspace_traversal_readback_impl(); }
