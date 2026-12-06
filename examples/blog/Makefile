# Builds the Castalia blog example with Delphi's command-line compiler (Borland MAKE).
#
#   make          build build\CastaliaBlog.exe
#   make clean    remove build output
#
# Needs COMPONENTES (Indy 10, json4delphi, Zeos 7.2.4 under zeos-7.2.4-stable) and,
# at run time, a 32-bit sqlite3.dll (or fbclient.dll for Firebird); see ..\..\docs\data.md.

DCC       = dcc32
INDYROOT  = $(COMPONENTES)\Indy10
INDY      = $(INDYROOT)\D7;$(INDYROOT)\Lib\System;$(INDYROOT)\Lib\Core;$(INDYROOT)\Lib\Protocols
JSON4D    = $(COMPONENTES)\ACBr\Fontes\Terceiros\json4delphi\src
ACBRINC   = $(COMPONENTES)\ACBr\Fontes\ACBrComum
ZEOS      = $(COMPONENTES)\zeos-7.2.4-stable\src
ZEOSDIRS  = $(ZEOS)\core;$(ZEOS)\dbc;$(ZEOS)\parsesql;$(ZEOS)\plain
SRC       = ..\..\src
BUILD     = build

DCCFLAGS  = -Q -N$(BUILD) -E$(BUILD) -U"$(SRC);$(INDY);$(JSON4D);$(ZEOSDIRS)" -I"$(SRC);$(ACBRINC);$(ZEOS)"

all: $(BUILD)\CastaliaBlog.exe

$(BUILD)\CastaliaBlog.exe: CastaliaBlog.dpr BlogText.pas BlogMigrations.pas BlogSeeders.pas $(SRC)\CastaliaSeed.pas BlogView.pas BlogAuth.pas BlogController.pas BlogPost.pas BlogComment.pas $(SRC)\CastaliaModel.pas $(SRC)\CastaliaDataGlass.pas $(SRC)\CastaliaData.pas $(SRC)\CastaliaQuery.pas $(SRC)\CastaliaDatabase.pas $(SRC)\CastaliaSchema.pas $(SRC)\CastaliaMigrate.pas $(SRC)\CastaliaDataZeos.pas $(SRC)\CastaliaApp.pas $(SRC)\CastaliaRouter.pas $(SRC)\CastaliaController.pas $(SRC)\CastaliaGlassBead.pas $(SRC)\CastaliaSession.pas $(SRC)\CastaliaAuth.pas $(SRC)\CastaliaCsrf.pas
	@if not exist $(BUILD)\nul mkdir $(BUILD)
	$(DCC) $(DCCFLAGS) CastaliaBlog.dpr

clean:
	@if exist $(BUILD)\nul rmdir /S /Q $(BUILD)
