# Builds the framework units (.dcu) in debug and release flavours.
# Borland MAKE, as shipped with Delphi 7 (needs the D7 dcc32 first on PATH).
#
#   make            build both
#   make debug      build\debug\*.dcu    (DEBUG defined, no optimization, asserts/range/overflow checks, debug info)
#   make release    build\release\*.dcu  (RELEASE defined, optimized, no checks, no debug info)
#   make clean      remove build\
#
# COMPONENTES is read from the environment (Indy 10 and json4delphi, see CLAUDE.md).

DCC       = dcc32
INDYROOT  = $(COMPONENTES)\Indy10
INDY      = $(INDYROOT)\D7;$(INDYROOT)\Lib\System;$(INDYROOT)\Lib\Core;$(INDYROOT)\Lib\Protocols
JSON4D    = $(COMPONENTES)\ACBr\Fontes\Terceiros\json4delphi\src
ACBRINC   = $(COMPONENTES)\ACBr\Fontes\ACBrComum
SRC       = src
BUILD     = build

COMMON    = -Q -U"$(SRC);$(INDY);$(JSON4D)" -I"$(SRC);$(ACBRINC)"
DEBUGFLAGS   = $(COMMON) -N0$(BUILD)\debug   -E$(BUILD)\debug   -DDEBUG   -$$D+ -$$L+ -$$Y+ -$$O- -$$C+ -$$Q+ -$$R+ -$$I+
RELEASEFLAGS = $(COMMON) -N0$(BUILD)\release -E$(BUILD)\release -DRELEASE -$$D- -$$L- -$$Y- -$$O+ -$$C- -$$Q- -$$R- -$$I-

UNITS = $(SRC)\CastaliaStrings.pas $(SRC)\CastaliaJson.pas $(SRC)\CastaliaHttp.pas \
        $(SRC)\CastaliaRouteConstraints.pas $(SRC)\CastaliaRouter.pas $(SRC)\CastaliaConfig.pas \
        $(SRC)\CastaliaContainer.pas $(SRC)\CastaliaStatic.pas $(SRC)\CastaliaBinder.pas \
        $(SRC)\CastaliaValidation.pas $(SRC)\CastaliaCrypto.pas $(SRC)\CastaliaCookies.pas \
        $(SRC)\CastaliaSession.pas $(SRC)\CastaliaPassword.pas $(SRC)\CastaliaCsrf.pas \
        $(SRC)\CastaliaAuth.pas $(SRC)\CastaliaController.pas $(SRC)\CastaliaRouteList.pas \
        $(SRC)\CastaliaMultipart.pas $(SRC)\CastaliaGzip.pas $(SRC)\CastaliaService.pas \
        $(SRC)\CastaliaViews.pas $(SRC)\CastaliaGlassBead.pas $(SRC)\CastaliaApp.pas

all: debug release

debug: $(BUILD)\debug\CastaliaApp.dcu

release: $(BUILD)\release\CastaliaApp.dcu

$(BUILD)\debug\CastaliaApp.dcu: $(SRC)\Castalia.inc $(UNITS)
	@if not exist $(BUILD)\debug\nul mkdir $(BUILD)\debug
	$(DCC) $(DEBUGFLAGS) $(UNITS)

$(BUILD)\release\CastaliaApp.dcu: $(SRC)\Castalia.inc $(UNITS)
	@if not exist $(BUILD)\release\nul mkdir $(BUILD)\release
	$(DCC) $(RELEASEFLAGS) $(UNITS)

clean:
	@if exist $(BUILD)\nul rmdir /S /Q $(BUILD)
