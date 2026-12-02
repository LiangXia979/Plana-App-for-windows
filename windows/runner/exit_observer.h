#ifndef RUNNER_EXIT_OBSERVER_H_
#define RUNNER_EXIT_OBSERVER_H_

// The observer is an internal, windowless invocation of the same executable.
bool RunExitObserverIfRequested(const wchar_t* arguments, const wchar_t* profile_override = nullptr);
void EnsureExitObserver();

#endif
