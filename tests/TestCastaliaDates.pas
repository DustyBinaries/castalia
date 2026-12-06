unit TestCastaliaDates;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, TestFramework, CastaliaDates;

type
  TTestCastaliaDates = class(TTestCase)
  private
    function Utc(Y, M, D, H, N, S: Word): TDateTime;
    procedure CheckIso(const AExpected, AText: string);
    procedure CheckNoIso(const AText: string);
    procedure CheckNoHttp(const AText: string);
  published
    procedure UnixRoundTrip;
    procedure UnixEpochAndKnownValue;
    procedure UtcNowIsCloseToTheClockAndKeepsMilliseconds;
    procedure HttpDateFormats;
    procedure HttpDateRoundTrips;
    procedure HttpDateRefusesOtherShapes;
    procedure IsoFormats;
    procedure IsoParsesDatesAndTimes;
    procedure IsoConvertsOffsetsToUtc;
    procedure IsoRefusesBadText;
  end;

implementation

function TTestCastaliaDates.Utc(Y, M, D, H, N, S: Word): TDateTime;
begin
  Result := EncodeDate(Y, M, D) + EncodeTime(H, N, S, 0);
end;

procedure TTestCastaliaDates.CheckIso(const AExpected, AText: string);
var
  D: TDateTime;
begin
  Check(TryParseIso8601(AText, D), 'should parse: ' + AText);
  CheckEquals(AExpected, FormatIso8601Utc(D), AText);
end;

procedure TTestCastaliaDates.CheckNoIso(const AText: string);
var
  D: TDateTime;
begin
  Check(not TryParseIso8601(AText, D), 'should refuse: ' + AText);
  CheckEquals(0, D, 'result cleared for ' + AText);
end;

procedure TTestCastaliaDates.CheckNoHttp(const AText: string);
var
  D: TDateTime;
begin
  Check(not TryParseHttpDate(AText, D), 'should refuse: ' + AText);
end;

procedure TTestCastaliaDates.UnixRoundTrip;
var
  I: Integer;
  V: Int64;
begin
  for I := 0 to 40 do
  begin
    V := Int64(I) * 86400 + 12345;
    CheckEquals(V, DateTimeToUnix(UnixToDateTime(V)));
  end;
  CheckEquals(-1, DateTimeToUnix(UnixToDateTime(-1)), 'before 1970');
  CheckEquals(2147483648, DateTimeToUnix(UnixToDateTime(2147483648)), 'past 2038');
end;

procedure TTestCastaliaDates.UnixEpochAndKnownValue;
begin
  CheckEquals(0, DateTimeToUnix(Utc(1970, 1, 1, 0, 0, 0)));
  CheckEquals(86400, DateTimeToUnix(Utc(1970, 1, 2, 0, 0, 0)));
  { 2026-12-03 14:18:18 UTC }
  CheckEquals(1796307498, DateTimeToUnix(Utc(2026, 12, 3, 14, 18, 18)));
  CheckEquals('2026-12-03T14:18:18Z', FormatIso8601Utc(UnixToDateTime(1796307498)));
end;

procedure TTestCastaliaDates.UtcNowIsCloseToTheClockAndKeepsMilliseconds;
var
  A, B: Int64;
  Bias: Double;
  TZ: Double;
begin
  A := UnixNow;
  B := DateTimeToUnix(UtcNow);
  Check(Abs(B - A) <= 2, 'UnixNow and UtcNow agree');
  { local time minus UTC is the zone offset: whole minutes, within +-14 h }
  TZ := (Now - UtcNow) * 24 * 60;
  Bias := Abs(TZ - Round(TZ));
  Check(Bias < 0.1, 'offset is a whole number of minutes');
  Check(Abs(TZ) <= 14 * 60 + 1, 'offset is plausible');
end;

procedure TTestCastaliaDates.HttpDateFormats;
begin
  CheckEquals('Thu, 03 Dec 2026 14:18:18 GMT', HttpDate(Utc(2026, 12, 3, 14, 18, 18)));
  CheckEquals('Sun, 01 Jan 2023 00:00:00 GMT', HttpDate(Utc(2023, 1, 1, 0, 0, 0)));
  CheckEquals('Thu, 01 Jan 1970 00:00:00 GMT', HttpDate(UnixToDateTime(0)));
  CheckEquals('Sat, 29 Feb 2020 23:59:59 GMT', HttpDate(Utc(2020, 2, 29, 23, 59, 59)));
end;

procedure TTestCastaliaDates.HttpDateRoundTrips;
var
  D: TDateTime;
begin
  Check(TryParseHttpDate('Thu, 03 Dec 2026 14:18:18 GMT', D));
  CheckEquals('2026-12-03T14:18:18Z', FormatIso8601Utc(D));
  Check(TryParseHttpDate(HttpDate(Utc(2020, 2, 29, 23, 59, 59)), D));
  CheckEquals('2020-02-29T23:59:59Z', FormatIso8601Utc(D));
  Check(TryParseHttpDate('Thu, 01 Jan 1970 00:00:00 GMT', D));
  CheckEquals(0, DateTimeToUnix(D));
end;

procedure TTestCastaliaDates.HttpDateRefusesOtherShapes;
begin
  CheckNoHttp('');
  CheckNoHttp('Thu, 03 Dec 2026 14:18:18');                    { no zone }
  CheckNoHttp('Thu, 03 Dec 2026 14:18:18 UTC');
  CheckNoHttp('Thursday, 03-Dec-26 14:18:18 GMT');             { RFC 850 }
  CheckNoHttp('Thu Dec  3 14:18:18 2026');                     { asctime }
  CheckNoHttp('Xxx, 03 Dec 2026 14:18:18 GMT');                { weekday }
  CheckNoHttp('Thu, 03 Foo 2026 14:18:18 GMT');                { month }
  CheckNoHttp('Thu, 31 Nov 2026 14:18:18 GMT');                { no such day }
  CheckNoHttp('Thu, 29 Feb 2026 14:18:18 GMT');                { 2026 is no leap year }
  CheckNoHttp('Thu, 03 Dec 2026 24:18:18 GMT');
  CheckNoHttp('Thu, 03 Dec 2026 14:60:18 GMT');
  CheckNoHttp('Thu, 03 Dec 2026 14:18:60 GMT');
  CheckNoHttp('Thu, 0a Dec 2026 14:18:18 GMT');
  CheckNoHttp('Thu, 03 Dec 2026 14:18:18 GMT ');
  CheckNoHttp('thu, 03 dec 2026 14:18:18 gmt');                { case matters }
end;

procedure TTestCastaliaDates.IsoFormats;
begin
  CheckEquals('2026-12-03T14:18:18Z', FormatIso8601Utc(Utc(2026, 12, 3, 14, 18, 18)));
  CheckEquals('1900-01-02T03:04:05Z', FormatIso8601Utc(Utc(1900, 1, 2, 3, 4, 5)));
  CheckEquals('1970-01-01T00:00:00Z', FormatIso8601Utc(UnixToDateTime(0)));
  { fractions are cut, not rounded up into the next second }
  CheckEquals('2026-12-03T14:18:18Z',
    FormatIso8601Utc(Utc(2026, 12, 3, 14, 18, 18) + EncodeTime(0, 0, 0, 999)));
end;

procedure TTestCastaliaDates.IsoParsesDatesAndTimes;
begin
  CheckIso('2026-12-03T00:00:00Z', '2026-12-03');
  CheckIso('2026-12-03T14:18:00Z', '2026-12-03T14:18');
  CheckIso('2026-12-03T14:18:18Z', '2026-12-03T14:18:18');
  CheckIso('2026-12-03T14:18:18Z', '2026-12-03T14:18:18Z');
  CheckIso('2026-12-03T14:18:18Z', '2026-12-03 14:18:18');
  CheckIso('2026-12-03T14:18:18Z', '2026-12-03T14:18:18.123456Z');
  CheckIso('2026-12-03T14:18:18Z', '2026-12-03T14:18:18.5');
  CheckIso('2020-02-29T00:00:00Z', '2020-02-29');
end;

procedure TTestCastaliaDates.IsoConvertsOffsetsToUtc;
begin
  CheckIso('2026-12-03T12:18:18Z', '2026-12-03T14:18:18+02:00');
  CheckIso('2026-12-03T17:18:18Z', '2026-12-03T14:18:18-03:00');
  CheckIso('2026-12-03T17:18:18Z', '2026-12-03T14:18:18-0300');
  CheckIso('2026-12-03T12:18:18Z', '2026-12-03T14:18:18+02');
  CheckIso('2026-12-03T08:48:18Z', '2026-12-03T14:18:18+05:30');
  { the offset crosses midnight and the year }
  CheckIso('2026-12-31T23:30:00Z', '2027-01-01T00:30:00+01:00');
  CheckIso('2027-01-01T01:30:00Z', '2026-12-31T22:30:00-03:00');
  CheckIso('2026-12-03T14:18:18Z', '2026-12-03T14:18:18+00:00');
end;

procedure TTestCastaliaDates.IsoRefusesBadText;
begin
  CheckNoIso('');
  CheckNoIso('2026');
  CheckNoIso('2026-12');
  CheckNoIso('2026/12/03');
  CheckNoIso('2026-13-01');
  CheckNoIso('2026-02-30');
  CheckNoIso('2026-12-3');
  CheckNoIso('20261203');
  CheckNoIso('2026-12-03T');
  CheckNoIso('2026-12-03T14');
  CheckNoIso('2026-12-03T14:18:');
  CheckNoIso('2026-12-03T24:00:00');
  CheckNoIso('2026-12-03T14:60:00');
  CheckNoIso('2026-12-03T14:18:60');
  CheckNoIso('2026-12-03T14:18:18.');
  CheckNoIso('2026-12-03T14:18:18Zx');
  CheckNoIso('2026-12-03T14:18:18+');
  CheckNoIso('2026-12-03T14:18:18+2:00');
  CheckNoIso('2026-12-03T14:18:18+24:00');
  CheckNoIso('2026-12-03T14:18:18+02:60');
  CheckNoIso('2026-12-03T14:18:18+02:0');
  CheckNoIso('2026-12-03X14:18:18');
  CheckNoIso('2026-12-03 ');
  CheckNoIso('abcd-ef-gh');
end;

initialization
  RegisterTest(TTestCastaliaDates.Suite);

end.
