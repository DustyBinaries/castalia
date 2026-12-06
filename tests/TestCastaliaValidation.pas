unit TestCastaliaValidation;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaStrings, CastaliaHttp, CastaliaRouter,
  CastaliaController, CastaliaApp, CastaliaValidation;

type
  TTestValidationHelpers = class(TTestCase)
  published
    procedure EmailAcceptsOrdinaryAddresses;
    procedure EmailRejectsMalformed;
    procedure UrlAcceptsHttpAndHttps;
    procedure UrlRejectsOthers;
    procedure DatesAreRealCalendarDates;
    procedure CharLengthCountsUtf8Characters;
  end;

  TTestValidator = class(TTestCase)
  private
    FSource: TStringList;
    FV: TCastaliaValidator;
    function Err(const AField: string): string;
    procedure ValidateNothing;
    procedure BadRule(const AField, ARules: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure RequiredFailsWhenAbsentEmptyOrBlank;
    procedure OptionalBlankFieldSkipsOtherRules;
    procedure FirstFailureWinsOnePerField;
    procedure ErrorsListsFieldsInRuleOrder;
    procedure RuleCanBeAddedInSeveralCalls;
    procedure IntegerAndNumeric;
    procedure MinMaxCompareLengthForText;
    procedure LengthIsCountedInCharactersNotBytes;
    procedure MinMaxCompareValueWithIntegerOrNumeric;
    procedure NumericRuleAfterMinStillNumeric;
    procedure BetweenForTextAndNumbers;
    procedure BooleanValues;
    procedure EmailUrlDateRules;
    procedure ConstraintStyleRules;
    procedure DigitsRule;
    procedure InAndNotInAreCaseSensitive;
    procedure SameAndDifferent;
    procedure DefaultMessages;
    procedure CustomMessageForRuleAndForField;
    procedure CustomMessageMayBeEmpty;
    procedure MalformedRulesRaiseAtDefinition;
    procedure BadRuleLeavesValidatorUnchanged;
    procedure ValidatorIsReusable;
    procedure ChainingReturnsSelf;
  end;

  TTestValidateFields = class(TTestCase)
  published
    procedure ParsesFieldAndRuleList;
    procedure AppendsToExistingErrors;
    procedure AcceptsNilErrors;
    procedure MalformedStringRaises;
  end;

  TSignupController = class(TCastaliaController)
  published
    procedure Store;
    procedure Update;
  end;

  TTestControllerValidate = class(TTestCase)
  private
    FApp: TCastaliaApp;
    function Post(const AUrl, ABody: string): TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ValidInputReachesTheAction;
    procedure InvalidInputAnswers422WithFields;
    procedure ValidatorObjectOverload;
    procedure NonJsonBodyIs400;
  end;

implementation

{ ---- helpers ---- }

procedure TTestValidationHelpers.EmailAcceptsOrdinaryAddresses;
begin
  Check(IsEmailAddress('ada@example.com'));
  Check(IsEmailAddress('a.b+tag@sub.example.org'));
  Check(IsEmailAddress('o''brien@example.co'));
  Check(IsEmailAddress('x@a-b.example.com'));
end;

procedure TTestValidationHelpers.EmailRejectsMalformed;
var
  I: Integer;
const
  Bad: array[0..14] of string = ('', 'plain', '@example.com', 'ada@', 'ada@example',
    'ada@@example.com', 'a@b@example.com', '.ada@example.com', 'ada.@example.com',
    'a..b@example.com', 'ada@-example.com', 'ada@example-.com', 'ada@example..com',
    'ada lovelace@example.com', 'ada@example.c');
begin
  for I := 0 to High(Bad) do
    CheckFalse(IsEmailAddress(Bad[I]), '"' + Bad[I] + '" must be rejected');
  CheckFalse(IsEmailAddress('ada@example.c0m'), 'TLD must be letters');
  CheckFalse(IsEmailAddress('ada@caf'#$C3#$A9'.com'), 'non-ASCII domain');
  CheckFalse(IsEmailAddress(StringOfChar('a', 65) + '@example.com'), 'local part too long');
  CheckFalse(IsEmailAddress('a@' + StringOfChar('b', 64) + '.com'), 'label too long');
  CheckFalse(IsEmailAddress('a@example.com'#13#10'Bcc: x@y.com'), 'header injection');
end;

procedure TTestValidationHelpers.UrlAcceptsHttpAndHttps;
begin
  Check(IsHttpUrl('http://example.com'));
  Check(IsHttpUrl('https://example.com/a/b?x=1&y=2#frag'));
  Check(IsHttpUrl('HTTPS://Example.COM:8443/path'));
  Check(IsHttpUrl('http://localhost'));
  Check(IsHttpUrl('http://example.com?q=1'));
end;

procedure TTestValidationHelpers.UrlRejectsOthers;
var
  I: Integer;
const
  Bad: array[0..13] of string = ('', 'example.com', 'ftp://example.com',
    'javascript:alert(1)', 'http://', 'http:///path', 'http://exa mple.com',
    'http://example.com:0', 'http://example.com:99999', 'http://example.com:ab',
    'http://example.com:', 'http://-bad.com', 'https:/example.com', 'http://a.com/"x"');
begin
  for I := 0 to High(Bad) do
    CheckFalse(IsHttpUrl(Bad[I]), '"' + Bad[I] + '" must be rejected');
end;

procedure TTestValidationHelpers.DatesAreRealCalendarDates;
begin
  Check(IsIsoDate('2026-12-03'));
  Check(IsIsoDate('2024-02-29'), 'leap year');
  Check(IsIsoDate('2000-02-29'), 'divisible by 400');
  CheckFalse(IsIsoDate('2026-02-29'));
  CheckFalse(IsIsoDate('1900-02-29'), 'divisible by 100 only');
  CheckFalse(IsIsoDate('2026-04-31'));
  CheckFalse(IsIsoDate('2026-13-01'));
  CheckFalse(IsIsoDate('2026-00-10'));
  CheckFalse(IsIsoDate('2026-01-00'));
  CheckFalse(IsIsoDate('26-01-01'));
  CheckFalse(IsIsoDate('2026/01/01'));
  CheckFalse(IsIsoDate('2026-1-01'));
  CheckFalse(IsIsoDate('2026-01-0a'));
  CheckFalse(IsIsoDate(''));
end;

procedure TTestValidationHelpers.CharLengthCountsUtf8Characters;
begin
  CheckEquals(0, CharLength(''));
  CheckEquals(3, CharLength('abc'));
  CheckEquals(4, CharLength('caf'#$C3#$A9));
  CheckEquals(1, CharLength(#$E2#$82#$AC), 'euro sign is 3 bytes');
  CheckEquals(1, CharLength(#$F0#$9F#$98#$80), 'emoji is 4 bytes');
end;

{ ---- validator ---- }

procedure TTestValidator.SetUp;
begin
  FSource := TStringList.Create;
  FV := TCastaliaValidator.Create;
end;

procedure TTestValidator.TearDown;
begin
  FV.Free;
  FSource.Free;
end;

procedure TTestValidator.ValidateNothing;
var
  Empty: TStringList;
begin
  Empty := TStringList.Create;
  try
    FV.Validate(Empty);
  finally
    Empty.Free;
  end;
end;

function TTestValidator.Err(const AField: string): string;
begin
  if FV.Errors.IndexOfName(AField) < 0 then Result := ''
  else Result := FV.Errors.Values[AField];
end;

procedure TTestValidator.BadRule(const AField, ARules: string);
var
  V: TCastaliaValidator;
begin
  V := TCastaliaValidator.Create;
  try
    try
      V.Rule(AField, ARules);
      Fail('expected EValidationError for "' + ARules + '"');
    except
      on EValidationError do ;
    end;
  finally
    V.Free;
  end;
end;

procedure TTestValidator.RequiredFailsWhenAbsentEmptyOrBlank;
begin
  FV.Rule('a', 'required');
  CheckFalse(FV.Validate(FSource), 'absent');
  CheckEquals('is required', Err('a'));
  FSource.Add('a=');
  CheckFalse(FV.Validate(FSource), 'empty');
  FSource.Clear;
  FSource.Add('a=   ');
  CheckFalse(FV.Validate(FSource), 'blank');
  FSource.Clear;
  FSource.Add('a=x');
  Check(FV.Validate(FSource));
  CheckEquals(0, FV.Errors.Count);
end;

procedure TTestValidator.OptionalBlankFieldSkipsOtherRules;
begin
  FV.Rule('email', 'email|min:5');
  Check(FV.Validate(FSource), 'absent optional field is fine');
  FSource.Add('email=');
  Check(FV.Validate(FSource), 'empty optional field is fine');
  FSource.Clear;
  FSource.Add('email=nope');
  CheckFalse(FV.Validate(FSource), 'but a present value is checked');
end;

procedure TTestValidator.FirstFailureWinsOnePerField;
begin
  FV.Rule('n', 'integer|min:5|max:3');
  FSource.Add('n=abc');
  CheckFalse(FV.Validate(FSource));
  CheckEquals(1, FV.Errors.Count);
  CheckEquals('must be an integer', Err('n'));
end;

procedure TTestValidator.ErrorsListsFieldsInRuleOrder;
begin
  FV.Rule('b', 'required');
  FV.Rule('a', 'required');
  FV.Validate(FSource);
  CheckEquals(2, FV.Errors.Count);
  CheckEquals('b', FV.Errors.Names[0]);
  CheckEquals('a', FV.Errors.Names[1]);
end;

procedure TTestValidator.RuleCanBeAddedInSeveralCalls;
begin
  FV.Rule('t', 'required');
  FV.Rule('t', 'max:3');
  FSource.Add('t=abcd');
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be at most 3 characters', Err('t'));
  ValidateNothing;                       { absent: required still applies }
  CheckEquals('is required', Err('t'));
end;

procedure TTestValidator.IntegerAndNumeric;
  procedure Case_(const ARule, AValue: string; AOk: Boolean);
  var
    V: TCastaliaValidator;
    S: TStringList;
  begin
    V := TCastaliaValidator.Create;
    S := TStringList.Create;
    try
      V.Rule('x', ARule);
      S.Add('x=' + AValue);
      CheckEquals(AOk, V.Validate(S), ARule + ' / "' + AValue + '"');
    finally
      S.Free;
      V.Free;
    end;
  end;
begin
  Case_('integer', '42', True);
  Case_('integer', '-7', True);
  Case_('integer', '0', True);
  Case_('integer', '1.5', False);
  Case_('integer', '+1', False);
  Case_('integer', '1e3', False);
  Case_('integer', '12a', False);
  Case_('integer', '-', False);
  Case_('integer', '1234567890123456789', False);   { 19 digits }
  Case_('numeric', '1.5', True);
  Case_('numeric', '-0.25', True);
  Case_('numeric', '7', True);
  Case_('numeric', '.5', False);
  Case_('numeric', '5.', False);
  Case_('numeric', '1.2.3', False);
  Case_('numeric', '1,5', False);
  Case_('numeric', 'abc', False);
end;

procedure TTestValidator.MinMaxCompareLengthForText;
begin
  FV.Rule('t', 'min:3|max:5');
  FSource.Add('t=ab');
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be at least 3 characters', Err('t'));
  FSource.Values['t'] := 'abcdef';
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be at most 5 characters', Err('t'));
  FSource.Values['t'] := 'abc';
  Check(FV.Validate(FSource));
  FSource.Values['t'] := 'abcde';
  Check(FV.Validate(FSource));
end;

procedure TTestValidator.LengthIsCountedInCharactersNotBytes;
begin
  FV.Rule('t', 'max:4');
  FSource.Add('t=caf'#$C3#$A9);                 { 4 characters, 5 bytes }
  Check(FV.Validate(FSource));
  FSource.Values['t'] := 'caf'#$C3#$A9'!';
  CheckFalse(FV.Validate(FSource));
end;

procedure TTestValidator.MinMaxCompareValueWithIntegerOrNumeric;
begin
  FV.Rule('age', 'integer|min:18|max:65');
  FSource.Add('age=9');
  CheckFalse(FV.Validate(FSource), '9 < 18 although "9" is one character');
  CheckEquals('must be at least 18', Err('age'));
  FSource.Values['age'] := '100';
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be at most 65', Err('age'));
  FSource.Values['age'] := '30';
  Check(FV.Validate(FSource));
  FV.Rule('price', 'numeric|min:0.5');
  FSource.Add('price=0.25');
  CheckFalse(FV.Validate(FSource));
  FSource.Values['price'] := '0.75';
  Check(FV.Validate(FSource));
  FV.Rule('neg', 'integer|min:-5');
  FSource.Add('neg=-6');
  CheckFalse(FV.Validate(FSource));
  FSource.Values['neg'] := '-5';
  Check(FV.Validate(FSource));
end;

procedure TTestValidator.NumericRuleAfterMinStillNumeric;
begin
  { 'integer' appears AFTER min, yet the field still compares as a number }
  FV.Rule('n', 'min:10|integer');
  FSource.Add('n=9');
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be at least 10', Err('n'));
  FSource.Values['n'] := 'abc';
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be a number', Err('n'));
end;

procedure TTestValidator.BetweenForTextAndNumbers;
begin
  FV.Rule('t', 'between:2,4');
  FV.Rule('n', 'integer|between:1,10');
  FSource.Add('t=a');
  FSource.Add('n=11');
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be between 2 and 4 characters', Err('t'));
  CheckEquals('must be between 1 and 10', Err('n'));
  FSource.Values['t'] := 'abcd';
  FSource.Values['n'] := '10';
  Check(FV.Validate(FSource));
  FSource.Values['t'] := 'abcde';
  CheckFalse(FV.Validate(FSource));
end;

procedure TTestValidator.BooleanValues;
var
  I: Integer;
const
  Good: array[0..8] of string = ('true', 'FALSE', '1', '0', 'Yes', 'no', 'ON', 'off', 'True');
begin
  FV.Rule('b', 'boolean');
  FSource.Add('b=');
  for I := 0 to High(Good) do
  begin
    FSource.Values['b'] := Good[I];
    Check(FV.Validate(FSource), Good[I]);
  end;
  FSource.Values['b'] := 'maybe';
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be true or false', Err('b'));
  FSource.Values['b'] := '2';
  CheckFalse(FV.Validate(FSource));
end;

procedure TTestValidator.EmailUrlDateRules;
begin
  FV.Rule('e', 'email');
  FV.Rule('u', 'url');
  FV.Rule('d', 'date');
  FSource.Add('e=nope');
  FSource.Add('u=ftp://x.com');
  FSource.Add('d=2026-02-30');
  CheckFalse(FV.Validate(FSource));
  CheckEquals(3, FV.Errors.Count);
  CheckEquals('must be a valid email address', Err('e'));
  CheckEquals('must be a valid http or https URL', Err('u'));
  CheckEquals('must be a date as yyyy-mm-dd', Err('d'));
  FSource.Values['e'] := 'ada@example.com';
  FSource.Values['u'] := 'https://example.com/x';
  FSource.Values['d'] := '2026-02-28';
  Check(FV.Validate(FSource));
end;

procedure TTestValidator.ConstraintStyleRules;
begin
  FV.Rule('a', 'alpha');
  FV.Rule('n', 'alnum');
  FV.Rule('s', 'slug');
  FV.Rule('u', 'uuid');
  FV.Rule('h', 'hex');
  FSource.Add('a=ab1');
  FSource.Add('n=ab_1');
  FSource.Add('s=Bad Slug');
  FSource.Add('u=123');
  FSource.Add('h=xyz');
  CheckFalse(FV.Validate(FSource));
  CheckEquals(5, FV.Errors.Count);
  FSource.Values['a'] := 'abc';
  FSource.Values['n'] := 'ab1';
  FSource.Values['s'] := 'a-slug';
  FSource.Values['u'] := '123e4567-e89b-12d3-a456-426614174000';
  FSource.Values['h'] := 'DEAD01';
  Check(FV.Validate(FSource));
end;

procedure TTestValidator.DigitsRule;
begin
  FV.Rule('pin', 'digits:4');
  FSource.Add('pin=123');
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be exactly 4 digits', Err('pin'));
  FSource.Values['pin'] := '12345';
  CheckFalse(FV.Validate(FSource));
  FSource.Values['pin'] := '12a4';
  CheckFalse(FV.Validate(FSource));
  FSource.Values['pin'] := '0123';
  Check(FV.Validate(FSource));
end;

procedure TTestValidator.InAndNotInAreCaseSensitive;
begin
  FV.Rule('lang', 'in:en,pt,es');
  FV.Rule('name', 'not_in:admin,root');
  FSource.Add('lang=PT');
  FSource.Add('name=Admin');
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must be one of: en,pt,es', Err('lang'));
  CheckEquals('', Err('name'), 'not_in is case-sensitive too');
  FSource.Values['lang'] := 'pt';
  FSource.Values['name'] := 'root';
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must not be one of: admin,root', Err('name'));
  FSource.Values['name'] := 'ada';
  Check(FV.Validate(FSource));
end;

procedure TTestValidator.SameAndDifferent;
begin
  FV.Rule('password', 'required|min:8');
  FV.Rule('password_again', 'required|same:password');
  FV.Rule('nickname', 'different:name');
  FSource.Add('password=secret123');
  FSource.Add('password_again=secret124');
  FSource.Add('name=ada');
  FSource.Add('nickname=ada');
  CheckFalse(FV.Validate(FSource));
  CheckEquals('must match password', Err('password_again'));
  CheckEquals('must be different from name', Err('nickname'));
  FSource.Values['password_again'] := 'secret123';
  FSource.Values['nickname'] := 'lovelace';
  Check(FV.Validate(FSource));
end;

procedure TTestValidator.DefaultMessages;
begin
  FV.Rule('a', 'required');
  FV.Validate(FSource);
  CheckEquals('a=is required', FV.Errors[0]);
end;

procedure TTestValidator.CustomMessageForRuleAndForField;
begin
  FV.Rule('a', 'required');
  FV.Rule('b', 'required');
  FV.Rule('c', 'max:2');
  FV.Message('', 'required', 'cannot be left empty');
  FV.Message('b', 'required', 'b is special');
  FV.Message('c', 'max', 'is too long');
  FSource.Add('c=abc');
  FV.Validate(FSource);
  CheckEquals('cannot be left empty', Err('a'));
  CheckEquals('b is special', Err('b'));
  CheckEquals('is too long', Err('c'));
  FV.Message('b', 'required', 'replaced');
  FV.Validate(FSource);
  CheckEquals('replaced', Err('b'));
end;

procedure TTestValidator.CustomMessageMayBeEmpty;
begin
  FV.Rule('a', 'required');
  FV.Message('a', 'required', '');
  FV.Validate(FSource);
  CheckEquals(1, FV.Errors.Count);
  CheckEquals('a=', FV.Errors[0]);
end;

procedure TTestValidator.MalformedRulesRaiseAtDefinition;
begin
  BadRule('a', 'nope');
  BadRule('a', 'required|nope');
  BadRule('a', 'required||max:3');
  BadRule('a', '');
  BadRule('', 'required');
  BadRule('a', 'required:1');
  BadRule('a', 'email:x');
  BadRule('a', 'min');
  BadRule('a', 'min:abc');
  BadRule('a', 'max:');
  BadRule('a', 'between:1');
  BadRule('a', 'between:5,1');
  BadRule('a', 'between:a,b');
  BadRule('a', 'digits:0');
  BadRule('a', 'digits:-2');
  BadRule('a', 'digits:x');
  BadRule('a', 'in');
  BadRule('a', 'in:a,,b');
  BadRule('a', 'not_in:');
  BadRule('a', 'same');
  BadRule('a', 'different:');
  BadRule('a', 'alpha:3');
end;

procedure TTestValidator.BadRuleLeavesValidatorUnchanged;
begin
  FV.Rule('a', 'required');
  try
    FV.Rule('a', 'max:3|bogus');
    Fail('expected EValidationError');
  except
    on EValidationError do ;
  end;
  try
    FV.Rule('z', 'bogus');
    Fail('expected EValidationError');
  except
    on EValidationError do ;
  end;
  FSource.Add('a=abcdefgh');
  Check(FV.Validate(FSource), 'the half-parsed max:3 was not kept');
  ValidateNothing;
  CheckEquals(1, FV.Errors.Count, 'field z was not created');
end;

procedure TTestValidator.ValidatorIsReusable;
begin
  FV.Rule('a', 'required');
  CheckFalse(FV.Validate(FSource));
  FSource.Add('a=x');
  Check(FV.Validate(FSource));
  CheckEquals(0, FV.Errors.Count, 'errors are reset on each run');
end;

procedure TTestValidator.ChainingReturnsSelf;
begin
  Check(FV.Rule('a', 'required').Rule('b', 'required') = FV);
  FV.Validate(FSource);
  CheckEquals(2, FV.Errors.Count);
end;

{ ---- ValidateFields ---- }

procedure TTestValidateFields.ParsesFieldAndRuleList;
var
  S, E: TStringList;
begin
  S := TStringList.Create;
  E := TStringList.Create;
  try
    S.Add('title=');
    S.Add('mail=nope');
    CheckFalse(ValidateFields(S, 'title = required|max:200 ; mail=email;', E));
    CheckEquals(2, E.Count);
    CheckEquals('is required', E.Values['title']);
    CheckEquals('must be a valid email address', E.Values['mail']);
    S.Values['title'] := 'ok';
    S.Values['mail'] := 'a@b.co';
    E.Clear;
    Check(ValidateFields(S, 'title=required;mail=email', E));
    CheckEquals(0, E.Count);
  finally
    E.Free;
    S.Free;
  end;
end;

procedure TTestValidateFields.AppendsToExistingErrors;
var
  S, E: TStringList;
begin
  S := TStringList.Create;
  E := TStringList.Create;
  try
    E.Add('earlier=something');
    CheckFalse(ValidateFields(S, 'a=required', E));
    CheckEquals(2, E.Count);
    CheckEquals('earlier=something', E[0]);
  finally
    E.Free;
    S.Free;
  end;
end;

procedure TTestValidateFields.AcceptsNilErrors;
var
  S: TStringList;
begin
  S := TStringList.Create;
  try
    CheckFalse(ValidateFields(S, 'a=required', nil));
  finally
    S.Free;
  end;
end;

procedure TTestValidateFields.MalformedStringRaises;
var
  S: TStringList;
  I: Integer;
const
  Bad: array[0..3] of string = ('required', '=required', 'a=nope', 'a=');
begin
  S := TStringList.Create;
  try
    for I := 0 to High(Bad) do
      try
        ValidateFields(S, Bad[I], nil);
        Fail('expected EValidationError for "' + Bad[I] + '"');
      except
        on EValidationError do ;
      end;
  finally
    S.Free;
  end;
end;

{ ---- controller ---- }

procedure TSignupController.Store;
begin
  if not Validate('name=required|max:10;email=required|email;age=integer|between:13,120') then
    Exit;
  Respond(200, '{"ok":true}');
end;

procedure TSignupController.Update;
var
  V: TCastaliaValidator;
begin
  V := TCastaliaValidator.Create;
  try
    V.Rule('name', 'required');
    V.Message('name', 'required', 'please give a name');
    if not Validate(V) then Exit;
    Respond(200, '{"ok":true}');
  finally
    V.Free;
  end;
end;

procedure TTestControllerValidate.SetUp;
begin
  FApp := TCastaliaApp.Create(0);
  FApp.Router.Post('/signup', TSignupController, 'Store');
  FApp.Router.Put('/signup', TSignupController, 'Update');
end;

procedure TTestControllerValidate.TearDown;
begin
  FApp.Free;
end;

function TTestControllerValidate.Post(const AUrl, ABody: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', AUrl, ABody);
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestControllerValidate.ValidInputReachesTheAction;
var
  R: TCastaliaResponse;
begin
  R := Post('/signup', '{"name":"Ada","email":"ada@example.com","age":36}');
  try
    CheckEquals(200, R.Status);
    CheckEquals('{"ok":true}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllerValidate.InvalidInputAnswers422WithFields;
var
  R: TCastaliaResponse;
begin
  R := Post('/signup', '{"name":"much too long a name","email":"nope","age":"7"}');
  try
    CheckEquals(422, R.Status);
    Check(Pos('"error":"Validation failed"', R.Body) > 0, R.Body);
    Check(Pos('"name":"must be at most 10 characters"', R.Body) > 0, R.Body);
    Check(Pos('"email":"must be a valid email address"', R.Body) > 0, R.Body);
    Check(Pos('"age":"must be between 13 and 120"', R.Body) > 0, R.Body);
  finally
    R.Free;
  end;
  R := Post('/signup', '{}');
  try
    CheckEquals(422, R.Status);
    Check(Pos('"name":"is required"', R.Body) > 0, R.Body);
    Check(Pos('"age"', R.Body) = 0, 'optional age is not reported: ' + R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestControllerValidate.ValidatorObjectOverload;
var
  R: TCastaliaResponse;
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('PUT', '/signup', '{"name":""}');
  try
    R := TCastaliaResponse.Create;
    try
      FApp.Handle(Req, R);
      CheckEquals(422, R.Status);
      Check(Pos('"name":"please give a name"', R.Body) > 0, R.Body);
    finally
      R.Free;
    end;
  finally
    Req.Free;
  end;
end;

procedure TTestControllerValidate.NonJsonBodyIs400;
var
  R: TCastaliaResponse;
begin
  R := Post('/signup', 'not json');
  try
    CheckEquals(400, R.Status);
  finally
    R.Free;
  end;
end;

initialization
  RegisterTest(TTestValidationHelpers.Suite);
  RegisterTest(TTestValidator.Suite);
  RegisterTest(TTestValidateFields.Suite);
  RegisterTest(TTestControllerValidate.Suite);

end.
