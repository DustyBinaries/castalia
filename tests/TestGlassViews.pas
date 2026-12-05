unit TestGlassViews;

{$I ..\src\Castalia.inc}

interface

uses
  Windows, Classes, SysUtils, TestFramework, CastaliaStrings, CastaliaGlassBead;

type
  TTestGlassViews = class(TTestCase)
  private
    FRoot: string;
    FEngine: TGlassEngine;
    FData: TGlassValue;
    procedure Write(const AView, AText: string; AAgeBumpSeconds: Integer = 0);
    function Page(const AView: string): string;
    procedure Fails(const AView: string; const AName: string; ALine: Integer;
      const AFragment: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ChildFillsTheLayoutYields;
    procedure YieldFallsBackToItsDefault;
    procedure YieldDefaultIsEscaped;
    procedure TextOutsideSectionsInAChildIsDropped;
    procedure SectionsAreCollectedEvenInsideIf;
    procedure ThreeLevelsChildWins;
    procedure SectionInAPlainTemplateShowsItsBodyOrTheOverride;
    procedure IncludeSharesDataAndTheLoopVariable;
    procedure DottedNamesAreFolders;
    procedure IncludeInsideLayoutAndSection;
    procedure MissingViewNamesTheTemplateAndLine;
    procedure ViewNamesCannotLeaveTheFolder;
    procedure NoEngineMeansAnError;
    procedure IncludeLoopIsStopped;
    procedure ParseErrorsInAnIncludedFileNameThatFile;
    procedure DirectiveMisuseIsRejected;
    procedure ChangedFilesAreReloaded;
    procedure AutoReloadCanBeSwitchedOff;
    procedure FlushDropsTheCache;
  end;

implementation

procedure TTestGlassViews.SetUp;
var
  Buf: array[0..MAX_PATH] of Char;
begin
  GetTempPath(MAX_PATH, Buf);
  FRoot := string(Buf) + 'castalia_views_test\';
  ForceDirectories(FRoot + 'partials');
  FEngine := TGlassEngine.Create(FRoot);
  FData := TGlassValue.Create(gkMap);
end;

procedure TTestGlassViews.TearDown;
var
  SR: TSearchRec;
begin
  FData.Free;
  FEngine.Free;
  if FindFirst(FRoot + 'partials\*', faAnyFile, SR) = 0 then
  begin
    repeat
      DeleteFile(FRoot + 'partials\' + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(FRoot + 'partials');
  if FindFirst(FRoot + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      DeleteFile(FRoot + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(FRoot);
end;

procedure TTestGlassViews.Write(const AView, AText: string; AAgeBumpSeconds: Integer);
var
  Path: string;
  FS: TFileStream;
begin
  Path := FRoot + StringReplace(AView, '/', '\', [rfReplaceAll]) + '.html';
  FS := TFileStream.Create(Path, fmCreate);
  try
    if AText <> '' then FS.WriteBuffer(AText[1], Length(AText));
    if AAgeBumpSeconds <> 0 then
      FileSetDate(FS.Handle, DateTimeToFileDate(Now + AAgeBumpSeconds / 86400));
  finally
    FS.Free;
  end;
end;

function TTestGlassViews.Page(const AView: string): string;
begin
  Result := FEngine.Render(AView, FData);
end;

procedure TTestGlassViews.Fails(const AView, AName: string; ALine: Integer;
  const AFragment: string);
begin
  try
    Page(AView);
    Fail('expected EGlassError for view ' + AView);
  except
    on E: EGlassError do
    begin
      CheckEquals(AName, E.TemplateName, 'template name');
      CheckEquals(ALine, E.Line, 'line');
      Check(Pos(AFragment, E.Message) > 0, 'message "' + E.Message + '" should mention "' + AFragment + '"');
    end;
  end;
end;

procedure TTestGlassViews.ChildFillsTheLayoutYields;
begin
  Write('layout', '<title>@yield(''title'')</title><main>@yield(''body'')</main>');
  Write('home',
    '@extends(''layout'')' + #10 +
    '@section(''title'', ''Home'')' + #10 +
    '@section(''body'')<p>{{ who }}</p>@endsection');
  FData.SetStr('who', 'Ana');
  CheckEquals('<title>Home</title><main><p>Ana</p></main>', Page('home'));
end;

procedure TTestGlassViews.YieldFallsBackToItsDefault;
begin
  Write('layout', '[@yield(''a'', ''dflt'')][@yield(''b'')][@yield(''c'', 2)]');
  Write('child', '@extends(''layout'')');
  CheckEquals('[dflt][][2]', Page('child'));
  Write('child', '@extends(''layout'')@section(''a'', ''mine'')', 10);   // a newer file time: the cache is keyed on it
  CheckEquals('[mine][][2]', Page('child'));
end;

procedure TTestGlassViews.YieldDefaultIsEscaped;
begin
  Write('layout', '@yield(''t'', ''<b>'')');
  Write('child', '@extends(''layout'')');
  CheckEquals('&lt;b&gt;', Page('child'));
end;

procedure TTestGlassViews.TextOutsideSectionsInAChildIsDropped;
begin
  Write('layout', '(@yield(''body''))');
  Write('child', 'junk @extends(''layout'')' + #10 + 'more junk {{ 1 }}' + #10 +
    '@section(''body'')ok@endsection' + #10 + 'tail');
  CheckEquals('(ok)', Page('child'));
end;

procedure TTestGlassViews.SectionsAreCollectedEvenInsideIf;
begin
  Write('layout', '(@yield(''body''))');
  Write('child', '@extends(''layout'')@if(show)@section(''body'')shown@endsection@endif');
  FData.SetBool('show', True);
  CheckEquals('(shown)', Page('child'));
  FData.SetBool('show', False);
  CheckEquals('()', Page('child'));
end;

procedure TTestGlassViews.ThreeLevelsChildWins;
begin
  Write('base', '<t>@yield(''title'', ''base title'')</t><s>@yield(''side'', ''no side'')</s><b>@yield(''body'')</b>');
  Write('mid', '@extends(''base'')@section(''title'', ''mid title'')@section(''side'', ''mid side'')');
  Write('page', '@extends(''mid'')@section(''title'', ''page title'')@section(''body'', ''page body'')');
  CheckEquals('<t>page title</t><s>mid side</s><b>page body</b>', Page('page'));
  CheckEquals('<t>mid title</t><s>mid side</s><b></b>', Page('mid'));
end;

procedure TTestGlassViews.SectionInAPlainTemplateShowsItsBodyOrTheOverride;
begin
  Write('layout', '<nav>@section(''nav'')default nav@endsection</nav>@yield(''body'')');
  Write('plain', '@extends(''layout'')');
  CheckEquals('<nav>default nav</nav>', Page('plain'), 'no override: its own body');
  Write('over', '@extends(''layout'')@section(''nav'')mine@endsection@section(''body'', ''B'')');
  CheckEquals('<nav>mine</nav>B', Page('over'), 'the child replaces it');
end;

procedure TTestGlassViews.IncludeSharesDataAndTheLoopVariable;
var
  L: TGlassValue;
begin
  L := FData.NewList('items');
  L.AddStr('a');
  L.AddStr('b');
  FData.SetStr('tag', 'li');
  Write('row', '<{{ tag }}>{{ loop.index }}:{{ i }}</{{ tag }}>');
  Write('list', '<ul>@foreach(items as i)@include(''row'')@endforeach</ul>');
  CheckEquals('<ul><li>1:a</li><li>2:b</li></ul>', Page('list'));
end;

procedure TTestGlassViews.DottedNamesAreFolders;
begin
  Write('partials/card', '[{{ t }}]');
  Write('page', '@include("partials.card")');
  FData.SetStr('t', 'x');
  CheckEquals('[x]', Page('page'));
  CheckEquals('[x]', Page('partials.card'));
end;

procedure TTestGlassViews.IncludeInsideLayoutAndSection;
begin
  Write('partials/head', '<head>{{ title }}</head>');
  Write('partials/foot', '<foot/>');
  Write('layout', '@include(''partials.head'')<body>@yield(''body'')</body>@include(''partials.foot'')');
  Write('page', '@extends(''layout'')@section(''body'')<i>@include(''partials.foot'')</i>@endsection');
  FData.SetStr('title', 'T');
  CheckEquals('<head>T</head><body><i><foot/></i></body><foot/>', Page('page'));
end;

procedure TTestGlassViews.MissingViewNamesTheTemplateAndLine;
begin
  Write('page', 'a' + #10 + '<p>@include(''nope'')</p>');
  Fails('page', 'page.html', 2, 'View "nope" not found');
  Write('child', #10 + '@extends(''gone'')');
  Fails('child', 'child.html', 2, 'View "gone" not found');
  Fails('absent', 'absent', 0, 'not found');
  CheckNull(FEngine.Find('absent'));
end;

procedure TTestGlassViews.ViewNamesCannotLeaveTheFolder;
begin
  Write('page', '@include(''..\x'')');
  Fails('page', 'page.html', 1, 'not found');
  CheckNull(FEngine.Find('../page'));
  CheckNull(FEngine.Find('..'));
  CheckNull(FEngine.Find('a..b'));
  CheckNull(FEngine.Find('.page'));
  CheckNull(FEngine.Find('c:\windows\win'));
  CheckNull(FEngine.Find(''));
  Check(FEngine.Find('page') <> nil);
end;

procedure TTestGlassViews.NoEngineMeansAnError;
begin
  try
    GlassRender('@include(''x'')', FData);
    Fail('expected EGlassError');
  except
    on E: EGlassError do
      Check(Pos('TGlassEngine', E.Message) > 0, E.Message);
  end;
end;

procedure TTestGlassViews.IncludeLoopIsStopped;
begin
  Write('a', 'a>@include(''b'')');
  Write('b', 'b>@include(''a'')');
  try
    Page('a');
    Fail('expected EGlassError');
  except
    on E: EGlassError do
      Check(Pos('nested too deep', E.Message) > 0, E.Message);
  end;
end;

procedure TTestGlassViews.ParseErrorsInAnIncludedFileNameThatFile;
begin
  Write('partials/bad', 'ok' + #10 + '{{ broken');
  Write('page', '@include(''partials.bad'')');
  try
    Page('page');
    Fail('expected EGlassError');
  except
    on E: EGlassError do
    begin
      CheckEquals('partials/bad.html', E.TemplateName);
      CheckEquals(2, E.Line);
    end;
  end;
end;

procedure TTestGlassViews.DirectiveMisuseIsRejected;
begin
  Write('a', '@if(true)@extends(''x'')@endif');
  Fails('a', 'a.html', 1, 'top level');
  Write('b', '@extends(''x'')' + #10 + '@extends(''y'')');
  Fails('b', 'b.html', 2, 'only one');
  Write('c', '@include(name)');
  Fails('c', 'c.html', 1, 'quoted name');
  Write('d', '@section(''x'')never closed');
  Fails('d', 'd.html', 1, 'Missing @endsection');
  Write('e', 'x' + #10 + '@endsection');
  Fails('e', 'e.html', 2, 'Unexpected @endsection');
  Write('f', '@yield');
  Fails('f', 'f.html', 1, 'needs');
  Write('g', '@include('''')');
  Fails('g', 'g.html', 1, 'needs a name');
end;

procedure TTestGlassViews.ChangedFilesAreReloaded;
begin
  Write('page', 'one');
  CheckEquals('one', Page('page'));
  Write('page', 'two', 10);
  CheckEquals('two', Page('page'));
  Write('page', 'three', 20);
  CheckEquals('three', Page('page'));
end;

procedure TTestGlassViews.AutoReloadCanBeSwitchedOff;
begin
  FEngine.AutoReload := False;
  Write('page', 'one');
  CheckEquals('one', Page('page'));
  Write('page', 'two', 10);
  CheckEquals('one', Page('page'), 'cached until flushed');
end;

procedure TTestGlassViews.FlushDropsTheCache;
begin
  FEngine.AutoReload := False;
  Write('page', 'one');
  CheckEquals('one', Page('page'));
  Write('page', 'two', 10);
  FEngine.Flush;
  CheckEquals('two', Page('page'));
end;

initialization
  RegisterTest(TTestGlassViews.Suite);

end.
