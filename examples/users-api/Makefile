# Builds the Castalia users API example with Delphi's command-line compiler.
# Written for Borland MAKE (ships with Delphi); also works with most simple make clones.
#
#   make                          build build\CastaliaUsersApi.exe
#   make clean                    remove build output
#   make -DCOMPONENTES=D:\comp    override the components root
#   make -DINDY=...               override Indy unit search path
#
# COMPONENTES is read from the environment (see ..\..\CLAUDE.md).

DCC       = dcc32
INDYROOT  = $(COMPONENTES)\Indy10
# D7 holds the precompiled .dcu and comes first; the Lib sources are only
# compiled for units that have no .dcu there
INDY      = $(INDYROOT)\D7;$(INDYROOT)\Lib\System;$(INDYROOT)\Lib\Core;$(INDYROOT)\Lib\Protocols
JSON4D    = $(COMPONENTES)\ACBr\Fontes\Terceiros\json4delphi\src
ACBRINC   = $(COMPONENTES)\ACBr\Fontes\ACBrComum
SRC       = ..\..\src
BUILD     = build

DCCFLAGS  = -Q -N$(BUILD) -E$(BUILD) -U"$(SRC);$(INDY);$(JSON4D)" -I"$(SRC);$(ACBRINC)"

FRAMEWORK = $(SRC)\Castalia.inc $(SRC)\CastaliaApp.pas $(SRC)\CastaliaHttp.pas \
            $(SRC)\CastaliaJson.pas $(SRC)\CastaliaStrings.pas $(SRC)\CastaliaRouteConstraints.pas $(SRC)\CastaliaRouter.pas $(SRC)\CastaliaRouteList.pas $(SRC)\CastaliaMultipart.pas $(SRC)\CastaliaGzip.pas $(SRC)\CastaliaViews.pas $(SRC)\CastaliaGlassBead.pas

all: $(BUILD)\CastaliaUsersApi.exe

$(BUILD)\CastaliaUsersApi.exe: CastaliaUsersApi.dpr UserController.pas ApiKeyGuard.pas $(FRAMEWORK)
	@if not exist $(BUILD)\nul mkdir $(BUILD)
	$(DCC) $(DCCFLAGS) CastaliaUsersApi.dpr

clean:
	@if exist $(BUILD)\nul rmdir /S /Q $(BUILD)
