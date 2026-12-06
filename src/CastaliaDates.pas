unit CastaliaDates;

{$I Castalia.inc}

{ Date and time helpers shared by the framework (ROADMAP phase 0, core utilities).

  Everything here is UTC: a TDateTime named ...Utc, or Unix seconds, is UTC. Local time is only
  ever produced by Delphi's Now, and only for display. The formats are the ones the web needs:

    HttpDate              'Thu, 03 Dec 2026 14:18:18 GMT'  (Last-Modified, Expires, Date)
    FormatIso8601Utc      '2026-12-03T14:18:18Z'           (JSON, logs)
    Unix seconds          Int64                            (job queue columns, tokens)

  The parsers return False on anything they do not understand; they never raise.

  Dates before 1899-12-30 are not supported: a negative TDateTime stores its time of day with
  the opposite sign, which breaks every Date + Time sum here (and in most Delphi 7 code). }

interface

uses
  SysUtils;

const
  { TDateTime of 1970-01-01 00:00:00, the Unix epoch. }
  UnixEpoch = 25569;

{ The current UTC time, with milliseconds. }
function UtcNow: TDateTime;

{ Unix seconds, UTC (rounded to the nearest second). }
function DateTimeToUnix(ADateTimeUtc: TDateTime): Int64;
function UnixToDateTime(AUnixSeconds: Int64): TDateTime;
function UnixNow: Int64;

{ RFC 7231 / RFC 1123 date, e.g. 'Thu, 03 Dec 2026 14:18:18 GMT'. ADateTimeUtc is UTC. }
function HttpDate(ADateTimeUtc: TDateTime): string;
{ Parses that format (the only one HTTP/1.1 senders must use; the obsolete RFC 850 and asctime
  forms are refused). The weekday name must be a real one but is not checked against the date. }
function TryParseHttpDate(const AText: string; out ADateTimeUtc: TDateTime): Boolean;

{ '2026-12-03T14:18:18Z' (whole seconds). }
function FormatIso8601Utc(ADateTimeUtc: TDateTime): string;
{ Accepts yyyy-mm-dd, or yyyy-mm-dd followed by 'T' or a space and hh:nn[:ss[.f...]], then
  optionally 'Z' or a +hh:nn / -hh:nn / +hhnn offset. The result is converted to UTC. A text
  without zone is taken as UTC, a date alone as midnight UTC. }
function TryParseIso8601(const AText: string; out ADateTimeUtc: TDateTime): Boolean;

implementation

uses
  Windows;

const
  DayNames: array[1..7] of string =
    ('Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat');
  MonthNames: array[1..12] of string =
    ('Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec');

function UtcNow: TDateTime;
var
  ST: TSystemTime;
begin
  GetSystemTime(ST);
  Result := EncodeDate(ST.wYear, ST.wMonth, ST.wDay) +
    EncodeTime(ST.wHour, ST.wMinute, ST.wSecond, ST.wMilliseconds);
end;

function DateTimeToUnix(ADateTimeUtc: TDateTime): Int64;
begin
  Result := Round((ADateTimeUtc - UnixEpoch) * 86400);
end;

function UnixToDateTime(AUnixSeconds: Int64): TDateTime;
begin
  Result := UnixEpoch + AUnixSeconds / 86400;
end;

function UnixNow: Int64;
begin
  Result := DateTimeToUnix(UtcNow);
end;

function HttpDate(ADateTimeUtc: TDateTime): string;
var
  Y, M, D, H, N, S, MS: Word;
begin
  DecodeDate(ADateTimeUtc, Y, M, D);
  DecodeTime(ADateTimeUtc, H, N, S, MS);
  Result := Format('%s, %.2d %s %.4d %.2d:%.2d:%.2d GMT',
    [DayNames[DayOfWeek(ADateTimeUtc)], D, MonthNames[M], Y, H, N, S]);
end;

{ AText[AFrom..AFrom+ACount-1] as a number; False unless they are all digits. }
function Digits(const AText: string; AFrom, ACount: Integer; out AValue: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  AValue := 0;
  if (AFrom < 1) or (AFrom + ACount - 1 > Length(AText)) then Exit;
  for I := AFrom to AFrom + ACount - 1 do
  begin
    if not (AText[I] in ['0'..'9']) then Exit;
    AValue := AValue * 10 + (Ord(AText[I]) - Ord('0'));
  end;
  Result := True;
end;

function TryParseHttpDate(const AText: string; out ADateTimeUtc: TDateTime): Boolean;
var
  Day, Year, Hour, Min, Sec, M, I: Integer;
  Name: string;
  Date, Time: TDateTime;
  Known: Boolean;
begin
  Result := False;
  ADateTimeUtc := 0;
  { 'Thu, 03 Dec 2026 14:18:18 GMT' }
  if Length(AText) <> 29 then Exit;
  if (AText[4] <> ',') or (AText[5] <> ' ') or (AText[8] <> ' ') or (AText[12] <> ' ') or
     (AText[17] <> ' ') or (AText[20] <> ':') or (AText[23] <> ':') or (AText[26] <> ' ') then
    Exit;
  if Copy(AText, 27, 3) <> 'GMT' then Exit;

  Name := Copy(AText, 1, 3);
  Known := False;
  for I := 1 to 7 do
    if Name = DayNames[I] then Known := True;
  if not Known then Exit;

  M := 0;
  Name := Copy(AText, 9, 3);
  for I := 1 to 12 do
    if Name = MonthNames[I] then M := I;
  if M = 0 then Exit;

  if not (Digits(AText, 6, 2, Day) and Digits(AText, 13, 4, Year) and
          Digits(AText, 18, 2, Hour) and Digits(AText, 21, 2, Min) and
          Digits(AText, 24, 2, Sec)) then
    Exit;
  if (Year < 1) or (Sec > 59) then Exit;     { no leap seconds in a TDateTime }
  if not TryEncodeDate(Year, M, Day, Date) then Exit;
  if not TryEncodeTime(Hour, Min, Sec, 0, Time) then Exit;
  ADateTimeUtc := Date + Time;
  Result := True;
end;

function FormatIso8601Utc(ADateTimeUtc: TDateTime): string;
var
  Y, M, D, H, N, S, MS: Word;
begin
  DecodeDate(ADateTimeUtc, Y, M, D);
  DecodeTime(ADateTimeUtc, H, N, S, MS);
  Result := Format('%.4d-%.2d-%.2dT%.2d:%.2d:%.2dZ', [Y, M, D, H, N, S]);
end;

function TryParseIso8601(const AText: string; out ADateTimeUtc: TDateTime): Boolean;
var
  Year, Month, Day, Hour, Min, Sec, OffH, OffM, P: Integer;
  Date, Time: TDateTime;
  Sign: Integer;
begin
  Result := False;
  ADateTimeUtc := 0;
  Hour := 0;
  Min := 0;
  Sec := 0;
  if Length(AText) < 10 then Exit;
  if not (Digits(AText, 1, 4, Year) and (AText[5] = '-') and Digits(AText, 6, 2, Month) and
          (AText[8] = '-') and Digits(AText, 9, 2, Day)) then
    Exit;
  if (Year < 1) or not TryEncodeDate(Year, Month, Day, Date) then Exit;
  Time := 0;
  P := 11;
  OffH := 0;
  OffM := 0;
  Sign := 0;

  if Length(AText) > 10 then
  begin
    if not (AText[11] in ['T', ' ']) then Exit;
    if not (Digits(AText, 12, 2, Hour) and (Length(AText) >= 16) and (AText[14] = ':') and
            Digits(AText, 15, 2, Min)) then
      Exit;
    P := 17;
    if (Length(AText) >= P) and (AText[P] = ':') then
    begin
      if not Digits(AText, P + 1, 2, Sec) then Exit;
      Inc(P, 3);
      if (Length(AText) >= P) and (AText[P] = '.') then
      begin
        Inc(P);
        if (P > Length(AText)) or not (AText[P] in ['0'..'9']) then Exit;
        while (P <= Length(AText)) and (AText[P] in ['0'..'9']) do Inc(P);   { dropped }
      end;
    end;
    if Sec > 59 then Exit;
    if not TryEncodeTime(Hour, Min, Sec, 0, Time) then Exit;

    if P <= Length(AText) then
    begin
      if AText[P] = 'Z' then
      begin
        if P <> Length(AText) then Exit;
      end
      else if AText[P] in ['+', '-'] then
      begin
        if AText[P] = '+' then Sign := 1 else Sign := -1;
        if not Digits(AText, P + 1, 2, OffH) then Exit;
        if (Length(AText) >= P + 3) and (AText[P + 3] = ':') then
        begin
          if (Length(AText) <> P + 5) or not Digits(AText, P + 4, 2, OffM) then Exit;
        end
        else if Length(AText) = P + 4 then
        begin
          if not Digits(AText, P + 3, 2, OffM) then Exit;
        end
        else if Length(AText) <> P + 2 then
          Exit;
        if (OffH > 23) or (OffM > 59) then Exit;
      end
      else
        Exit;
    end;
  end;

  { local = UTC + offset, so UTC = local - offset }
  ADateTimeUtc := Date + Time - Sign * (OffH * 60 + OffM) / 1440;
  Result := True;
end;

end.
