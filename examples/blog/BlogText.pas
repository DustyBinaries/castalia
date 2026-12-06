unit BlogText;

{ Text helpers for the blog (pure, no framework state). }

interface

uses
  SysUtils, CastaliaStrings;

{ URL slug from a UTF-8 title: lower case ASCII letters and digits separated by single
  hyphens. Latin letters with accents are folded ("Ação" gives "acao"); other
  characters act as separators. At most MaxLen characters, never ending in a hyphen.
  May return '' (a title with no letters or digits). }
function Slugify(const ATitle: TCString; AMaxLen: Integer = 80): TCString;

implementation

{ The base letter for the second byte of a UTF-8 sequence C3 xx (Latin-1 supplement). }
function FoldLatin1(B: Byte): string;
begin
  case B of
    $80..$85, $A0..$A5: Result := 'a';
    $86, $A6: Result := 'ae';
    $87, $A7: Result := 'c';
    $88..$8B, $A8..$AB: Result := 'e';
    $8C..$8F, $AC..$AF: Result := 'i';
    $91, $B1: Result := 'n';
    $92..$96, $98, $B2..$B6, $B8: Result := 'o';
    $99..$9C, $B9..$BC: Result := 'u';
    $9D, $BD, $BF: Result := 'y';
    $9F: Result := 'ss';
  else
    Result := '';
  end;
end;

function Slugify(const ATitle: TCString; AMaxLen: Integer): TCString;
var
  Src: string;
  I: Integer;
  C: Char;
  Piece: string;
  Pending: Boolean;       { a separator is waiting for the next letter }
begin
  Src := CStrToUtf8(ATitle);
  Result := '';
  Pending := False;
  I := 1;
  while I <= Length(Src) do
  begin
    C := Src[I];
    Piece := '';
    if C in ['A'..'Z'] then
      Piece := Chr(Ord(C) + 32)
    else if C in ['a'..'z', '0'..'9'] then
      Piece := C
    else if (C = #$C3) and (I < Length(Src)) then
    begin
      Piece := FoldLatin1(Ord(Src[I + 1]));
      Inc(I);               { the second byte belongs to this character }
    end;
    if Piece = '' then
      Pending := True
    else
    begin
      if Pending and (Result <> '') then Result := Result + '-';
      Pending := False;
      Result := Result + Piece;
    end;
    Inc(I);
  end;
  if Length(Result) > AMaxLen then
    Result := Copy(Result, 1, AMaxLen);
  while (Result <> '') and (Result[Length(Result)] = '-') do
    Delete(Result, Length(Result), 1);
end;

end.
