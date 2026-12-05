# Builds the Castalia todo example with Delphi's command-line compiler.
# Written for Borland MAKE (ships with Delphi); same layout as the users example.
#
#   make                          build build\CastaliaTodoApp.exe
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

FRAMEWORK = $(SRC)\Castalia.inc $(SRC)\CastaliaStrings.pas $(SRC)\CastaliaJson.pas \
            $(SRC)\CastaliaConfig.pas $(SRC)\CastaliaContainer.pas $(SRC)\CastaliaHttp.pas \
            $(SRC)\CastaliaRouteConstraints.pas $(SRC)\CastaliaRouter.pas $(SRC)\CastaliaRouteList.pas $(SRC)\CastaliaStatic.pas $(SRC)\CastaliaBinder.pas $(SRC)\CastaliaValidation.pas $(SRC)\CastaliaCrypto.pas $(SRC)\CastaliaCookies.pas $(SRC)\CastaliaSession.pas $(SRC)\CastaliaGlassBead.pas $(SRC)\CastaliaController.pas $(SRC)\CastaliaApp.pas $(SRC)\CastaliaMultipart.pas $(SRC)\CastaliaGzip.pas $(SRC)\CastaliaViews.pas

all: $(BUILD)\CastaliaTodoApp.exe

$(BUILD)\CastaliaTodoApp.exe: CastaliaTodoApp.dpr TodoStore.pas TodoController.pas TodoAuth.pas TodoPages.pas $(FRAMEWORK)
	@if not exist $(BUILD)\nul mkdir $(BUILD)
	$(DCC) $(DCCFLAGS) CastaliaTodoApp.dpr

clean:
	@if exist $(BUILD)\nul rmdir /S /Q $(BUILD)
