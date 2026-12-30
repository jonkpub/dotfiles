// Mock only the documented policy syscalls. This fixture never supplies a
// filesystem path, and the production helper has no runtime test override.
#ifdef __APPLE__
#define _DARWIN_C_SOURCE 1
#endif
#include <assert.h>
#ifdef __APPLE__
#include <sys/resource.h>
#else
#include <sys/resource.h>
#define __APPLE__ 1
#define IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES 3
#define IOPOL_SCOPE_PROCESS 0
#define IOPOL_MATERIALIZE_DATALESS_FILES_OFF 1
#endif
static int set_status, get_status, set_calls, get_calls;
static int mock_set(int type, int scope, int policy) {
    assert(type == IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES);
    assert(scope == IOPOL_SCOPE_PROCESS);
    assert(policy == IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
    set_calls++;
    return set_status;
}
static int mock_get(int type, int scope) {
    assert(type == IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES);
    assert(scope == IOPOL_SCOPE_PROCESS);
    get_calls++;
    return get_status;
}
#define setiopolicy_np mock_set
#define getiopolicy_np mock_get
#include "../../core/traversal_guard.h"
int main(void) {
    set_status = -1; get_status = IOPOL_MATERIALIZE_DATALESS_FILES_OFF;
    assert(!workspace_traversal_enable_impl());
    assert(set_calls == 1 && get_calls == 0);
    set_status = 0; get_status = -1;
    assert(!workspace_traversal_enable_impl());
    get_status = 0;
    assert(!workspace_traversal_enable_impl());
    get_status = 2;
    assert(!workspace_traversal_enable_impl());
    get_status = IOPOL_MATERIALIZE_DATALESS_FILES_OFF | 4;
    assert(!workspace_traversal_enable_impl());
    get_status = IOPOL_MATERIALIZE_DATALESS_FILES_OFF;
    assert(workspace_traversal_enable_impl());
    assert(workspace_traversal_readback_impl());
    return 0;
}
