# Builds magister.exe with Delphi's command-line compiler (Borland MAKE).
#
#   make          build build\Magister.exe
#   make clean    remove build output
#
# Magister uses only the Delphi RTL: no Indy, no JSON, no framework units.

DCC       = dcc32
BUILD     = build
DCCFLAGS  = -Q -N$(BUILD) -E$(BUILD)

all: $(BUILD)\Magister.exe

$(BUILD)\Magister.exe: Magister.dpr MagisterCommands.pas MagisterGenerators.pas MagisterProject.pas ..\src\CastaliaVersion.pas
	@if not exist $(BUILD)\nul mkdir $(BUILD)
	$(DCC) $(DCCFLAGS) Magister.dpr

clean:
	@if exist $(BUILD)\nul rmdir /S /Q $(BUILD)
