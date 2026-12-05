unit TestGlassBead;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, Contnrs, TestFramework, CastaliaStrings, CastaliaGlassBead;

type
  {$M+}
  TTestPerson = class(TPersistent)
  private
    FName: string;
    FAge: Integer;
    FAdmin: Boolean;
    FBoss: TTestPerson;
  published
    property Name: string read FName write FName;
    property Age: Integer read FAge write FAge;
    property Admin: Boolean read FAdmin write FAdmin;
    property Boss: TTestPerson read FBoss write FBoss;
  end;
  {$M-}

  TTestGlassBead = class(TTestCase)
  private
    FData: TGlassValue;
    function R(const ATemplate: string): string;
    procedure Fails(const ATemplate: string; ALine: Integer; const AFragment: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure PlainTextPassesThrough;
    procedure EchoEscapesAndRawDoesNot;
    procedure EscapeCoversQuotesAndLeavesUtf8Alone;
    procedure CommentsAreDropped;
    procedure AtEscapesAndEmailsStayText;
    procedure PathsReachMapsListsAndMissingIsEmpty;
    procedure ScalarsPrintPredictably;
    procedure IfElseifElse;
    procedure ComparisonsAndLogic;
    procedure TruthinessRules;
    procedure ForeachWithLoopVariable;
    procedure ForeachEmptyBranch;
    procedure NestedForeachKeepsOuterLoop;
    procedure ForeachOverStringsAndObjectLists;
    procedure ObjectsExposePublishedProperties;
    procedure FiltersChain;
    procedure DefaultFilterFillsBlanks;
    procedure LengthCountsCharactersNotBytes;
    procedure UpperLowerLeaveUtf8Alone;
    procedure StringLiteralsMayHoldDelimiters;
    procedure ParenthesesInDirectiveArguments;
    procedure ErrorsNameTheTemplateAndLine;
    procedure UnbalancedBlocksAreErrors;
    procedure TemplateCanBeRenderedManyTimes;
    procedure FromFileReadsUtf8AndBom;
  end;

implementation

const
  Euro = #$E2#$82#$AC;

procedure TTestGlassBead.SetUp;
begin
  FData := TGlassValue.Create(gkMap);
end;

procedure TTestGlassBead.TearDown;
begin
  FData.Free;
end;

function TTestGlassBead.R(const ATemplate: string): string;
begin
  Result := GlassRender(ATemplate, FData);
end;

procedure TTestGlassBead.Fails(const ATemplate: string; ALine: Integer;
  const AFragment: string);
begin
  try
    GlassRender(ATemplate, FData);
    Fail('expected EGlassError for: ' + ATemplate);
  except
    on E: EGlassError do
    begin
      CheckEquals(ALine, E.Line, 'line of: ' + ATemplate);
      Check(Pos(AFragment, E.Message) > 0, 'message "' + E.Message + '" should mention "' + AFragment + '"');
      Check(Pos('template (line ' + IntToStr(ALine) + ')', E.Message) = 1, E.Message);
    end;
  end;
end;

procedure TTestGlassBead.PlainTextPassesThrough;
begin
  CheckEquals('', R(''));
  CheckEquals('<p>hello</p>' + #13#10 + 'x { y } z', R('<p>hello</p>' + #13#10 + 'x { y } z'));
end;

procedure TTestGlassBead.EchoEscapesAndRawDoesNot;
begin
  FData.SetStr('s', '<b>&</b>');
  CheckEquals('&lt;b&gt;&amp;&lt;/b&gt;', R('{{ s }}'));
  CheckEquals('<b>&</b>', R('{!! s !!}'));
  CheckEquals('[&lt;b&gt;&amp;&lt;/b&gt;]', R('[{{s}}]'));
end;

procedure TTestGlassBead.EscapeCoversQuotesAndLeavesUtf8Alone;
begin
  CheckEquals('&quot;a&quot; &#39;b&#39;', GlassEscape('"a" ''b'''));
  CheckEquals('caf' + #$C3#$A9 + ' ' + Euro, GlassEscape('caf' + #$C3#$A9 + ' ' + Euro));
  FData.SetStr('s', 'caf' + #$C3#$A9 + ' <' + Euro + '>');
  CheckEquals('caf' + #$C3#$A9 + ' &lt;' + Euro + '&gt;', R('{{ s }}'));
end;

procedure TTestGlassBead.CommentsAreDropped;
begin
  CheckEquals('ab', R('a{{-- gone {{ x }} @if --}}b'));
  CheckEquals('a' + #10 + 'b', R('a{{-- two' + #10 + 'lines --}}' + #10 + 'b'));
end;

procedure TTestGlassBead.AtEscapesAndEmailsStayText;
begin
  CheckEquals('a@b.com', R('a@b.com'));
  CheckEquals('@if is text', R('@@if is text'));
  CheckEquals('{{ not evaluated }}', R('@{{ not evaluated }}'));
  CheckEquals('@unknown and @', R('@unknown and @'));
  CheckEquals('a@else.org', R('@if(true)a@else.org@endif'), 'looks like an address: text');
  CheckEquals('x@if(true)', R('x@if(true)'), 'an opening directive glued to a word is text');
  CheckEquals('b', R('@if(false)a@else@if(true)b@endif@endif'), 'a directive may follow another directly');
end;

procedure TTestGlassBead.PathsReachMapsListsAndMissingIsEmpty;
var
  User, Tags: TGlassValue;
begin
  User := FData.NewMap('user');
  User.SetStr('name', 'Ana');
  User.NewMap('address').SetStr('city', 'Recife');
  Tags := User.NewList('tags');
  Tags.AddStr('a');
  Tags.AddStr('b');
  CheckEquals('Ana', R('{{ user.name }}'));
  CheckEquals('Recife', R('{{ user.address.city }}'));
  CheckEquals('b', R('{{ user.tags.1 }}'));
  CheckEquals('ANA', R('{{ USER.NAME | upper }}'), 'names ignore case');
  CheckEquals('[][][]', R('[{{ nope }}][{{ user.nope.deeper }}][{{ user.tags.9 }}]'));
end;

procedure TTestGlassBead.ScalarsPrintPredictably;
begin
  FData.SetFloat('f', 1.5);
  FData.SetInt('n', -7);
  FData.SetBool('yes', True);
  FData.SetBool('no', False);
  CheckEquals('1.5|-7|1||', R('{{ f }}|{{ n }}|{{ yes }}|{{ no }}|{{ null }}'));
  CheckEquals('2.25|12', R('{{ 2.25 }}|{{ 12 }}'), 'literals');
end;

procedure TTestGlassBead.IfElseifElse;
const
  T = '@if(n == 1)one@elseif(n == 2)two@else many@endif';
begin
  FData.SetInt('n', 1);
  CheckEquals('one', R(T));
  FData.SetInt('n', 2);
  CheckEquals('two', R(T));
  FData.SetInt('n', 3);
  CheckEquals(' many', R(T));
  CheckEquals('', R('@if(nope)x@endif'));
  CheckEquals('[x]', R('[@if (true)x@endif]'), 'space before the parenthesis');
  CheckEquals('<ok>', R('@if(true)@if(false)a@else<@if(1==1)ok@endif>@endif@endif'), 'nested');
end;

procedure TTestGlassBead.ComparisonsAndLogic;
begin
  FData.SetInt('n', 10);
  FData.SetStr('s', 'abc');
  FData.SetStr('digits', '10');
  CheckEquals('1', R('{{ n > 9 }}'));
  CheckEquals('', R('{{ n < 9 }}'));
  CheckEquals('1', R('{{ n >= 10 && n <= 10 }}'));
  CheckEquals('1', R('{{ n == ''10'' }}'), 'number against numeric text');
  CheckEquals('1', R('{{ digits == 10 }}'));
  CheckEquals('', R('{{ digits == ''010'' }}'), 'two texts compare as text');
  CheckEquals('1', R('{{ s == "abc" }}'));
  CheckEquals('1', R('{{ s != "abd" }}'));
  CheckEquals('1', R('{{ s < "abd" }}'));
  CheckEquals('1', R('{{ !false && (false || true) }}'));
  CheckEquals('1', R('{{ missing == null }}'));
  CheckEquals('1', R('{{ true == 1 }}'), 'a boolean compares by truth');
  CheckEquals('', R('{{ 1 == 2 || 3 == 4 }}'));
  CheckEquals('1', R('{{ 1 == 1 || boom }}'), 'no short-circuit needed: boom is just null');
end;

procedure TTestGlassBead.TruthinessRules;
begin
  FData.SetStr('empty', '');
  FData.SetStr('zero', '0');
  FData.SetInt('n0', 0);
  FData.NewList('none');
  FData.NewList('some').AddInt(1);
  CheckEquals('[][][][][][]', R('[@if(empty)x@endif][@if(n0)x@endif][@if(none)x@endif][@if(missing)x@endif][@if(false)x@endif][@if(null)x@endif]'));
  CheckEquals('[x][x][x][x]', R('[@if(zero)x@endif][@if(some)x@endif][@if(1)x@endif][@if("a")x@endif]'),
    'the text "0" is true: only empty text is false');
end;

procedure TTestGlassBead.ForeachWithLoopVariable;
var
  L: TGlassValue;
begin
  L := FData.NewList('todos');
  L.AddMap.SetStr('title', 'a');
  L.AddMap.SetStr('title', 'b');
  L.AddMap.SetStr('title', 'c');
  CheckEquals('1:a,2:b,3:c',
    R('@foreach(todos as t){{ loop.index }}:{{ t.title }}@if(!loop.last),@endif@endforeach'));
  CheckEquals('012', R('@foreach(todos as t){{ loop.index0 }}@endforeach'));
  CheckEquals('F*L',
    R('@foreach(todos as t)@if(loop.first)F@elseif(loop.last)L@else*@endif@endforeach'));
  CheckEquals('3', R('@foreach(todos as t)@if(loop.last){{ loop.count }}@endif@endforeach'));
  CheckEquals('[]', R('[{{ loop.index }}]'), 'loop does not exist outside a loop');
  CheckEquals('[]', R('@foreach(todos as t)@endforeach[{{ t.title }}]'), 'loop variable does not leak');
end;

procedure TTestGlassBead.ForeachEmptyBranch;
begin
  FData.NewList('none');
  CheckEquals('<none>', R('@foreach(none as x)X@empty<none>@endforeach'));
end;

procedure TTestGlassBead.NestedForeachKeepsOuterLoop;
var
  Rows, Cols: TGlassValue;
  I: Integer;
begin
  Rows := FData.NewList('rows');
  for I := 1 to 2 do
  begin
    Cols := Rows.AddMap.NewList('cols');
    Cols.AddInt(I * 10);
    Cols.AddInt(I * 10 + 1);
  end;
  CheckEquals('1:10,11;2:20,21;',
    R('@foreach(rows as r){{ loop.index }}:@foreach(r.cols as c){{ c }}@if(!loop.last),@endif@endforeach;@endforeach'));
  CheckEquals('12', R('@foreach(rows as r)@foreach(r.cols as c)@endforeach{{ loop.index }}@endforeach'), 'the outer loop is back after the inner one');
end;

procedure TTestGlassBead.ForeachOverStringsAndObjectLists;
var
  SL: TStringList;
  OL: TObjectList;
  P: TTestPerson;
begin
  SL := TStringList.Create;
  OL := TObjectList.Create(True);
  try
    SL.Add('x');
    SL.Add('y');
    P := TTestPerson.Create;
    P.Name := 'Zed';
    OL.Add(P);
    FData.SetObject('strings', SL);
    FData.SetObject('people', OL);
    CheckEquals('xy', R('@foreach(strings as s){{ s }}@endforeach'));
    CheckEquals('Zed', R('@foreach(people as p){{ p.name }}@endforeach'));
    CheckEquals('2|1', R('{{ strings | length }}|{{ people | length }}'));
  finally
    OL.Free;
    SL.Free;
  end;
end;

procedure TTestGlassBead.ObjectsExposePublishedProperties;
var
  Ana, Boss: TTestPerson;
begin
  Ana := TTestPerson.Create;
  Boss := TTestPerson.Create;
  try
    Ana.Name := 'Ana <1>';
    Ana.Age := 33;
    Ana.Admin := True;
    Ana.Boss := Boss;
    Boss.Name := 'Bia';
    FData.SetObject('p', Ana);
    CheckEquals('Ana &lt;1&gt;|33|1|Bia|', R('{{ p.name }}|{{ p.age }}|{{ p.admin }}|{{ p.boss.name }}|{{ p.boss.boss.name }}'));
    CheckEquals('[]', R('[{{ p.nosuchproperty }}]'));
    CheckEquals('adult', R('@if(p.age >= 18 && p.admin)adult@endif'));
  finally
    Boss.Free;
    Ana.Free;
  end;
end;

procedure TTestGlassBead.FiltersChain;
begin
  FData.SetStr('s', '  Hello  ');
  CheckEquals('HELLO', R('{{ s | trim | upper }}'));
  CheckEquals('hello', R('{{ s|trim|lower }}'));
  CheckEquals('5', R('{{ s | trim | length }}'));
  CheckEquals('1', R('{{ (s | trim) == "Hello" }}'), 'filters inside parentheses');
  CheckEquals('&lt;B&gt;', R('{{ "<b>" | upper }}'), 'filter output is still escaped');
  CheckEquals('<B>', R('{!! "<b>" | upper !!}'));
  CheckEquals('x', R('@if(true || false | upper)x@endif'));
end;

procedure TTestGlassBead.DefaultFilterFillsBlanks;
begin
  FData.SetStr('name', 'Ana');
  FData.SetStr('blank', '');
  CheckEquals('Ana|n/a|n/a|7', R('{{ name | default("n/a") }}|{{ blank | default(''n/a'') }}|{{ nope | default("n/a") }}|{{ nope | default(7) }}'));
end;

procedure TTestGlassBead.LengthCountsCharactersNotBytes;
begin
  FData.SetStr('s', 'a' + #$C3#$A9 + Euro);
  CheckEquals('3', R('{{ s | length }}'));
  CheckEquals('0', R('{{ nope | length }}'));
end;

procedure TTestGlassBead.UpperLowerLeaveUtf8Alone;
begin
  FData.SetStr('s', 'abc ' + #$C3#$A9 + Euro);
  CheckEquals('ABC ' + #$C3#$A9 + Euro, R('{{ s | upper }}'));
  FData.SetStr('t', 'ABC ' + #$C3#$89);
  CheckEquals('abc ' + #$C3#$89, R('{{ t | lower }}'));
end;

procedure TTestGlassBead.StringLiteralsMayHoldDelimiters;
begin
  CheckEquals('a}}b', R('{{ "a}}b" }}'));
  CheckEquals('x !!} y', R('{!! "x !!} y" !!}'));
  CheckEquals('it&#39;s', R('{{ "it\''s" }}'));
  CheckEquals('&quot;q&quot;', R('{{ ''\"q\"'' }}'));
end;

procedure TTestGlassBead.ParenthesesInDirectiveArguments;
begin
  FData.SetInt('n', 2);
  CheckEquals('y', R('@if((n == 2) && (n > 1))y@endif'));
  CheckEquals('y', R('@if(n == 2 && "a)b" == "a)b")y@endif'));
end;

procedure TTestGlassBead.ErrorsNameTheTemplateAndLine;
begin
  Fails('ok' + #10 + '{{ a ', 2, 'Unterminated');
  Fails('{{ }}', 1, 'Empty expression');
  Fails('x' + #10 + #10 + '{{ a b }}', 3, 'Unexpected "b"');
  Fails('{{ a = 1 }}', 1, '==');
  Fails('{{ a | nosuch }}', 1, 'Unknown filter "nosuch"');
  Fails('{{ a | default }}', 1, 'takes 1 argument');
  Fails('{{ "open }}', 1, 'Unterminated');
  Fails('{{ (a }}', 1, 'Missing ")"');
  Fails('{{-- never closed', 1, 'Unterminated comment');
  Fails('{!! a }}', 1, 'Unterminated');
  Fails('a' + #10 + '@if(', 2, 'Missing ")"');
  Fails('@if x@endif', 1, 'needs');
  Fails('@foreach(list)@endforeach', 1, 'as');
  Fails('@foreach(list as 1x)@endforeach', 1, 'not a valid');
  Fails('{{ # }}', 1, 'Unexpected "#"');
end;

procedure TTestGlassBead.UnbalancedBlocksAreErrors;
begin
  Fails('a' + #10 + '@if(true)' + #10 + 'b', 2, 'Missing @endif');
  Fails('@foreach(x as y)' + #10 + #10 + 'b', 1, 'Missing @endforeach');
  Fails('x' + #10 + '@endif', 2, 'Unexpected @endif');
  Fails('@else', 1, 'Unexpected @else');
  Fails('@empty', 1, 'Unexpected @empty');
  Fails('@if(true)@foreach(l as i)@endif@endforeach', 1, 'Unexpected @endif');
  Fails('@if(true)a@else b @else c@endif', 1, 'Unexpected @else');
end;

procedure TTestGlassBead.TemplateCanBeRenderedManyTimes;
var
  T: TGlassTemplate;
  A, B: TGlassValue;
begin
  A := TGlassValue.Create(gkMap);
  B := TGlassValue.Create(gkMap);
  T := TGlassTemplate.Create('Hi {{ name }}@foreach(l as i) {{ i }}@endforeach', 'greet');
  try
    A.SetStr('name', 'A');
    A.NewList('l').AddInt(1);
    B.SetStr('name', 'B');
    CheckEquals('Hi A 1', T.Render(A));
    CheckEquals('Hi B', T.Render(B));
    CheckEquals('Hi A 1', T.Render(A));
    CheckEquals('Hi ', T.Render(nil), 'no data at all');
    CheckEquals('greet', T.Name);
  finally
    T.Free;
    B.Free;
    A.Free;
  end;
end;

procedure TTestGlassBead.FromFileReadsUtf8AndBom;
var
  Dir, FileName: string;
  FS: TFileStream;
  Src: string;
  T: TGlassTemplate;
begin
  Dir := ExtractFilePath(ParamStr(0));
  FileName := Dir + 'glassbead_test.html';
  Src := #$EF#$BB#$BF + 'caf' + #$C3#$A9 + ' {{ x }}' + #10 + '{{ broken';
  FS := TFileStream.Create(FileName, fmCreate);
  try
    FS.WriteBuffer(Src[1], Length(Src));
  finally
    FS.Free;
  end;
  try
    try
      TGlassTemplate.FromFile(FileName).Free;
      Fail('expected EGlassError');
    except
      on E: EGlassError do
      begin
        CheckEquals('glassbead_test.html', E.TemplateName);
        CheckEquals(2, E.Line);
      end;
    end;
    Src := #$EF#$BB#$BF + 'caf' + #$C3#$A9 + ' {{ x }}';
    FS := TFileStream.Create(FileName, fmCreate);
    try
      FS.WriteBuffer(Src[1], Length(Src));
    finally
      FS.Free;
    end;
    FData.SetStr('x', Euro);
    T := TGlassTemplate.FromFile(FileName);
    try
      CheckEquals('caf' + #$C3#$A9 + ' ' + Euro, T.Render(FData));
    finally
      T.Free;
    end;
  finally
    DeleteFile(FileName);
  end;
end;


initialization
  RegisterTest(TTestGlassBead.Suite);

end.
