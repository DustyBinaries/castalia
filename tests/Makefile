# Builds and runs the Castalia DUnit suite (Borland MAKE, as shipped with Delphi).
#
#   make          build build\CastaliaTests.exe
#   make test     build, then run it (exit code != 0 on failure)
#   make clean    remove build output
#
# COMPONENTES is read from the environment (see ..\CLAUDE.md).
# Override DUnit location with: make -DDUNIT=D:\dunit\src

DCC       = dcc32
DUNIT     = C:\dev\lib\dunit\src
INDYROOT  = $(COMPONENTES)\Indy10
INDY      = $(INDYROOT)\D7;$(INDYROOT)\Lib\System;$(INDYROOT)\Lib\Core;$(INDYROOT)\Lib\Protocols
JSON4D    = $(COMPONENTES)\ACBr\Fontes\Terceiros\json4delphi\src
ACBRINC   = $(COMPONENTES)\ACBr\Fontes\ACBrComum
SRC       = ..\src
MAGISTER  = ..\magister
EXAMPLE   = ..\examples\users-api
TODO      = ..\examples\todo-app
BLOG      = ..\examples\blog
BUILD     = build
ZEOS      = $(COMPONENTES)\zeos-7.2.4-stable\src
ZEOSDIRS  = $(ZEOS)\core;$(ZEOS)\dbc;$(ZEOS)\parsesql;$(ZEOS)\plain
DATABUILD = build\data

MUSES     = ..\muses\mailer
MUSEM     = ..\muses\metrics
DCCFLAGS  = -Q -N$(BUILD) -E$(BUILD) -U"$(SRC);$(MUSES);$(MUSEM);$(DUNIT);$(INDY);$(JSON4D)" -I"$(SRC);$(ACBRINC)"

FRAMEWORK = $(SRC)\Castalia.inc $(SRC)\CastaliaHttp.pas $(SRC)\CastaliaJson.pas \
            $(SRC)\CastaliaRouter.pas $(SRC)\CastaliaStrings.pas $(SRC)\CastaliaConfig.pas $(SRC)\CastaliaContainer.pas $(SRC)\CastaliaStatic.pas $(SRC)\CastaliaRouteConstraints.pas $(SRC)\CastaliaBinder.pas $(SRC)\CastaliaValidation.pas $(SRC)\CastaliaCrypto.pas $(SRC)\CastaliaCookies.pas $(SRC)\CastaliaSession.pas $(SRC)\CastaliaPassword.pas $(SRC)\CastaliaCsrf.pas $(SRC)\CastaliaAuth.pas $(SRC)\CastaliaController.pas $(SRC)\CastaliaRouteList.pas $(SRC)\CastaliaMultipart.pas $(SRC)\CastaliaGzip.pas $(SRC)\CastaliaService.pas $(SRC)\CastaliaViews.pas $(SRC)\CastaliaData.pas $(SRC)\CastaliaDataFake.pas $(SRC)\CastaliaDataGlass.pas $(SRC)\CastaliaQuery.pas $(SRC)\CastaliaDatabase.pas $(SRC)\CastaliaSchema.pas $(SRC)\CastaliaMigrate.pas

all: $(BUILD)\CastaliaTests.exe

$(BUILD)\CastaliaTests.exe: CastaliaTests.dpr TestCastaliaQuery.pas TestCastaliaModel.pas $(SRC)\CastaliaModel.pas TestCastaliaSeed.pas $(SRC)\CastaliaSeed.pas TestCastaliaDates.pas $(SRC)\CastaliaDates.pas TestCastaliaServices.pas $(SRC)\CastaliaCache.pas $(SRC)\CastaliaEvents.pas $(SRC)\CastaliaScheduler.pas TestCastaliaQueue.pas $(SRC)\CastaliaQueue.pas TestCastaliaLog.pas $(SRC)\CastaliaLog.pas TestCastaliaMetrics.pas $(SRC)\CastaliaMetrics.pas TestCastaliaAppOps.pas TestCastaliaMuse.pas $(SRC)\CastaliaMuse.pas $(MUSES)\MailerMuse.pas $(MUSEM)\MetricsMuse.pas TestMetricsMuse.pas TestCastaliaTls.pas TestCastaliaSecurity.pas TestCastaliaMail.pas $(SRC)\CastaliaMail.pas TestCastaliaMailSmtp.pas $(SRC)\CastaliaMailSmtp.pas TestCastaliaDatabase.pas TestCastaliaSchema.pas TestBlog.pas $(BLOG)\BlogText.pas $(BLOG)\BlogView.pas $(BLOG)\BlogAuth.pas $(BLOG)\BlogController.pas $(BLOG)\BlogPost.pas $(BLOG)\BlogComment.pas $(SRC)\CastaliaDataGlass.pas TestCastaliaPipeline.pas TestCastaliaUploads.pas TestCastaliaServer.pas TestMagister.pas $(MAGISTER)\MagisterGenerators.pas $(MAGISTER)\MagisterProject.pas $(MAGISTER)\MagisterCommands.pas $(SRC)\CastaliaVersion.pas TestGlassBead.pas TestGlassViews.pas $(SRC)\CastaliaGlassBead.pas TestCastaliaAuth.pas TestCastaliaSession.pas TestCastaliaValidation.pas TestCastaliaRouteFeatures.pas TestCastaliaController.pas TestCastaliaStatic.pas TestTodoApp.pas $(TODO)\TodoStore.pas $(TODO)\TodoController.pas $(TODO)\TodoAuth.pas $(TODO)\TodoPages.pas TestCastaliaApp.pas TestCastaliaContainer.pas TestCastaliaConfig.pas TestCastaliaStrings.pas TestCastaliaJson.pas TestCastaliaRouter.pas TestCastaliaHttp.pas TestUsersApi.pas $(EXAMPLE)\UserController.pas $(EXAMPLE)\ApiKeyGuard.pas $(FRAMEWORK)
	@if not exist $(BUILD)\nul mkdir $(BUILD)
	$(DCC) $(DCCFLAGS) CastaliaTests.dpr

test: all
	$(BUILD)\CastaliaTests.exe

clean:
	@if exist $(BUILD)\nul rmdir /S /Q $(BUILD)

# The mock SMTP server's own tests (Python 3.8+ on PATH).
test-tools:
	python -I tools\test_mock_smtp.py

# Adapter tests: need Zeos 7.2.4 and a native client (sqlite3.dll or winsqlite3.dll).
# Set CASTALIA_FB_DB (and optionally _HOST/_USER/_PASSWORD) to include Firebird.
$(DATABUILD)\CastaliaDataTests.exe: CastaliaDataTests.dpr TestCastaliaDataAdapters.pas $(BLOG)\BlogMigrations.pas $(BLOG)\BlogPost.pas $(BLOG)\BlogComment.pas $(BLOG)\BlogSeeders.pas $(SRC)\CastaliaSeed.pas $(SRC)\CastaliaQueue.pas $(SRC)\CastaliaQueueDb.pas $(SRC)\CastaliaModel.pas $(SRC)\CastaliaDataZeos.pas $(SRC)\CastaliaDatabase.pas $(SRC)\CastaliaData.pas $(SRC)\CastaliaQuery.pas
	@if not exist $(DATABUILD)\nul mkdir $(DATABUILD)
	$(DCC) -Q -N$(DATABUILD) -E$(DATABUILD) -U"$(SRC);$(DUNIT);$(ZEOSDIRS);$(BLOG)" -I"$(SRC);$(ZEOS)" CastaliaDataTests.dpr

test-data: $(DATABUILD)\CastaliaDataTests.exe
	$(DATABUILD)\CastaliaDataTests.exe

# ---- Load test and leak checks (docs/loadtest.md) ----
# FastMM4 comes from FASTMM (override with: make -DFASTMM=...). The leak builds use their own
# options file (leaks\FastMM4Options.inc) on a copy of FastMM4.pas under build\leaks\fastmm.
FASTMM    = C:\dev\lib\FastMM
LEAKBUILD = build\leaks
LOADBUILD = build\load
LEAKFLAGS = -Q -GD -DLEAKCHECK -N$(LEAKBUILD) -E$(LEAKBUILD) -U"$(LEAKBUILD)\fastmm;$(SRC);$(MUSES);$(MUSEM);$(DUNIT);$(INDY);$(JSON4D)" -I"$(SRC);$(ACBRINC)"
LOADFLAGS = -Q -N$(LOADBUILD) -E$(LOADBUILD) -U"$(SRC);$(INDY);$(JSON4D)" -I"$(SRC);$(ACBRINC)"
LOADARGS  = -c 8 -n 2000 -rounds 3

leaks-prepare:
	@if not exist $(LEAKBUILD)\fastmm\nul mkdir $(LEAKBUILD)\fastmm
	@copy /Y "$(FASTMM)\FastMM4.pas" $(LEAKBUILD)\fastmm
	@copy /Y "$(FASTMM)\FastMM4Messages.pas" $(LEAKBUILD)\fastmm
	@copy /Y leaks\FastMM4Options.inc $(LEAKBUILD)\fastmm
	@if not exist $(BUILD)\nul mkdir $(BUILD)
	@copy /Y "$(FASTMM)\FullDebugMode DLL\Precompiled\FastMM_FullDebugMode.dll" $(BUILD)

# The whole DUnit suite under FastMM full debug mode: fails on any leak or memory error.
# The exe goes to build\ (some tests find files relative to it) under another name, so the
# program file is copied: CastaliaTestsLeaks.dpr is generated and ignored by git.
test-leaks: leaks-prepare
	@copy /Y CastaliaTests.dpr CastaliaTestsLeaks.dpr
	$(DCC) $(LEAKFLAGS) -E$(BUILD) CastaliaTestsLeaks.dpr
	leaks\run.bat $(BUILD)\CastaliaTestsLeaks.exe

# Throughput and latency of the server, and heap growth over rounds.
load-build:
	@if not exist $(LOADBUILD)\nul mkdir $(LOADBUILD)
	$(DCC) $(LOADFLAGS) load\CastaliaLoad.dpr

# Other arguments: run $(LOADBUILD)\CastaliaLoad.exe yourself (see the top of load\CastaliaLoad.dpr).
load: load-build
	$(LOADBUILD)\CastaliaLoad.exe $(LOADARGS)

# The same traffic under FastMM: leaks after the app is freed fail the run.
load-leaks: leaks-prepare
	$(DCC) $(LEAKFLAGS) -E$(BUILD) load\CastaliaLoad.dpr
	leaks\run.bat $(BUILD)\CastaliaLoad.exe -c 4 -n 500 -rounds 3
