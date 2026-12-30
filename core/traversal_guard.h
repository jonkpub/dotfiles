#ifndef WORKSTATION_TRAVERSAL_GUARD_H
#define WORKSTATION_TRAVERSAL_GUARD_H
#ifdef __APPLE__
#include <sys/resource.h>
#endif

/* Process-wide policy. The exact readback must be OFF; error or missing SDK
 * support is not permission to inspect even the first path component. */
static inline int workspace_traversal_readback_impl(void) {
#if defined(__APPLE__) && defined(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES) && defined(IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    return getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
                          IOPOL_SCOPE_PROCESS) == IOPOL_MATERIALIZE_DATALESS_FILES_OFF;
#elif defined(__linux__)
    return 1; /* unchanged Linux behavior, not a Darwin policy claim */
#else
    return 0;
#endif
}
static inline int workspace_traversal_enable_impl(void) {
#if defined(__APPLE__) && defined(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES) && defined(IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    if (setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
                       IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)) return 0;
#endif
    return workspace_traversal_readback_impl();
}
#endif
