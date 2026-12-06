{ Options for the leak-check builds (make test-leaks, make load-leaks): FastMM4 in full debug
  mode, writing leaks and memory errors to <exe>_MemoryManager_EventLog.txt, never showing a
  message box and reporting leaks without a debugger attached. The Makefile copies this file
  next to a copy of FastMM4.pas so the stock FastMM4Options.inc is left alone.
  FastMM_FullDebugMode.dll must sit next to the exe (the Makefile copies it too). }

{$define ASMVersion}
{$define UseCustomFixedSizeMoveRoutines}
{$define UseCustomVariableSizeMoveRoutines}
{$define DetectMMOperationsAfterUninstall}
{$define NoMessageBoxes}
{$define FullDebugMode}
{$define RawStackTraces}
{$define LogErrorsToFile}
{$define LogMemoryLeakDetailToFile}
{$define ClearLogFileOnStartup}
{$define AlwaysAllocateTopDown}
{$define SuppressFreeMemErrorsInsideException}
{$define EnableMemoryLeakReporting}
{$define HideExpectedLeaksRegisteredByPointer}
{$define EnableBackwardCompatibleMMSharing}
