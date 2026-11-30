#ifndef RUNNER_RECENT_SESSIONS_H_
#define RUNNER_RECENT_SESSIONS_H_

#include <windows.h>
#include <filesystem>
#include <string>
#include <vector>

void InitializeRecentSessions(const std::filesystem::path& profile, const char* version);
bool RecentSessionsEnabled();
bool SetRecentSessionsEnabled(bool enabled);
std::string CurrentSessionId();
std::string PreviousSessionId();
std::string ClaimInterruptedSession();
std::vector<std::string> PreviousSessions();
void RecordSessionEvent(const char* event, DWORD error);
void RecordSessionFault(const char* line);
void RecordWindowState(bool visible, bool minimized, bool active) noexcept;
FILETIME SessionCreationTime();

#endif
