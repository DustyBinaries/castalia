# Builds the Castalia hello world example (console program and Windows Service).
# Written for Borland MAKE (ships with Delphi); also works with most simple make clones.
#
#   make                          build build\CastaliaHello.exe
#   make clean                    remove build output
#
# COMPONENTES is read from the environment (see ..\..\CLAUDE.md).

DCC       = dcc32
INDYROOT  = $(COMPONENTES)\Indy10
INDY      = $(INDYROOT)\D7;$(INDYROOT)\Lib\System;$(INDYROOT)\Lib\Core;$(INDYROOT)\Lib\Protocols
JSON4D    = $(COMPONENTES)\ACBr\Fontes\Terceiros\json4delphi\src
ACBRINC   = $(COMPONENTES)\ACBr\Fontes\ACBrComum
SRC       = ..\..\src
BUILD     = build

DCCFLAGS  = -Q -N$(BUILD) -E$(BUILD) -U"$(SRC);$(INDY);$(JSON4D)" -I"$(SRC);$(ACBRINC)"

FRAMEWORK = $(SRC)\Castalia.inc $(SRC)\CastaliaApp.pas $(SRC)\CastaliaHttp.pas \
            $(SRC)\CastaliaJson.pas $(SRC)\CastaliaStrings.pas $(SRC)\CastaliaRouteConstraints.pas \
            $(SRC)\CastaliaRouter.pas $(SRC)\CastaliaRouteList.pas $(SRC)\CastaliaService.pas \
            $(SRC)\CastaliaMultipart.pas $(SRC)\CastaliaGzip.pas $(SRC)\CastaliaGlassBead.pas

all: $(BUILD)\CastaliaHello.exe

$(BUILD)\CastaliaHello.exe: CastaliaHello.dpr $(FRAMEWORK)
	@if not exist $(BUILD)\nul mkdir $(BUILD)
	$(DCC) $(DCCFLAGS) CastaliaHello.dpr

clean:
	@if exist $(BUILD)\nul rmdir /S /Q $(BUILD)
