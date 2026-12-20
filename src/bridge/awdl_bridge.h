#ifndef AWDL_BRIDGE_H
#define AWDL_BRIDGE_H

// Plain C view of the C++ core for the Swift app (imported as module
// AWDLBridge). Strings returned as char * are malloc'd: free them with
// awdl_free. NULL means "nothing" or failure, as described per function.

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// Sends one command line to the daemon (socket from AWDLGUARD_SOCKET or the
// default path) and returns its JSON reply, or NULL if it couldn't be reached.
char *awdl_request(const char *command);

// awdl::HelperState as a number.
enum { AWDL_HELPER_NOT_INSTALLED = 0, AWDL_HELPER_NOT_RUNNING = 1, AWDL_HELPER_OUTDATED = 2, AWDL_HELPER_READY = 3 };
int awdl_helper_state(bool daemon_reachable, const char *daemon_version, const char *app_version,
                      bool launchd_plist_installed);

// Shell command that runs <bundle>/Contents/Resources/helper/<script> with the bundle path.
char *awdl_helper_shell_command(const char *bundle_path, const char *script);

// "..." AppleScript string literal.
char *awdl_applescript_quote(const char *s);

// True while the app runs from a mounted disk image or App Translocation.
bool awdl_running_from_disk_image(const char *bundle_path);

// Samples nettop for `seconds` and returns the busiest `limit` processes as JSON
// [{"process","pid","in","out"}] (bytes per interval), or NULL if nettop failed.
char *awdl_net_usage_json(int seconds, int limit);

// "game", "streaming" or "launcher" when the process belongs to a known game,
// else NULL.
char *awdl_game_kind_for_process(const char *process_name);

// The process's full name (nettop cuts names at 15 characters), or NULL.
char *awdl_process_name(int pid);

void awdl_free(char *p);

#ifdef __cplusplus
}
#endif

#endif
