unit CastaliaPassword;

{$I Castalia.inc}

{ Password hashing (ROADMAP phase 6: authentication).

      Stored := HashPassword('correct horse');          // keep this string in the user table
      if VerifyPassword('correct horse', Stored) then ...
      if PasswordNeedsRehash(Stored) then ...           // after a good login: re-hash and save

  Algorithm: PBKDF2-HMAC-SHA256 (RFC 8018) with a random 16-byte salt per password, on top
  of CastaliaCrypto (Delphi 7 has no bcrypt/argon2 and this stays dependency free). The
  result is a self-describing string

      pbkdf2-sha256$<iterations>$<salt hex>$<hash hex>

  so the cost can be raised later without invalidating old hashes: PasswordNeedsRehash
  tells you which stored hashes are below the current PasswordIterations (or are
  malformed/foreign) and should be replaced the next time the user logs in.

  Notes
    - Passwords are hashed as their UTF-8 bytes. No normalisation or trimming is done.
    - VerifyPassword never raises on a bad or foreign stored string: it returns False.
      The comparison is constant-time.
    - Hashing is slow ON PURPOSE (that is the defence against stolen databases). It also
      means a login request costs real CPU: keep it behind a login throttle
      (CastaliaAuth has one) because Indy runs one thread per connection.
    - Set PasswordIterations once at start-up if the hardware allows a higher cost;
      lowering it is only for tests. }

interface

uses
  SysUtils, CastaliaStrings, CastaliaCrypto;

const
  { Cost used for new hashes. OWASP's guidance for PBKDF2-HMAC-SHA256 is 600000; this
    default is lower because the hash is pure Pascal on Delphi 7 (see docs/auth.md).
    Raise PasswordIterations on fast hardware. }
  DefaultPasswordIterations = 120000;
  MinPasswordIterations = 1000;          { a stored hash below this is rejected as too weak }
  MaxPasswordIterations = 10000000;      { stops a hostile stored string from stalling a thread }
  { Longest password (UTF-8 bytes) that is hashed or verified. HMAC re-hashes a key longer
    than 64 bytes in every round, so an unbounded password is a cheap way to stall threads.
    Longer ones never verify; HashPassword refuses them. }
  MaxPasswordBytes = 1024;

var
  { Iteration count for NEW hashes and the bar PasswordNeedsRehash measures against.
    Set it once at start-up, before serving requests (it is not guarded by a lock). }
  PasswordIterations: Integer = DefaultPasswordIterations;

{ Hashes with a fresh random salt (raises ECryptoError if the OS has no random source,
  or for an empty password: that is never right). }
function HashPassword(const APassword: TCString): TCString;
function VerifyPassword(const APassword, AStored: TCString): Boolean;
{ True when AStored is not a valid pbkdf2-sha256 string, or uses fewer iterations than
  PasswordIterations. }
function PasswordNeedsRehash(const AStored: TCString): Boolean;

implementation

const
  Scheme = 'pbkdf2-sha256';
  SaltBytes = 16;
  HashBytes = 32;

{ ---- stored format ---- }

function Nibble(C: AnsiChar): Integer;
begin
  case C of
    '0'..'9': Result := Ord(C) - Ord('0');
    'a'..'f': Result := Ord(C) - Ord('a') + 10;   { lowercase only: ToHex never writes uppercase }
  else
    Result := -1;
  end;
end;

function FromHex(const AHex: AnsiString; out ABytes: AnsiString): Boolean;
var
  I, Hi, Lo: Integer;
begin
  ABytes := '';
  Result := False;
  if (Length(AHex) = 0) or Odd(Length(AHex)) then Exit;
  SetLength(ABytes, Length(AHex) div 2);
  for I := 1 to Length(ABytes) do
  begin
    Hi := Nibble(AHex[I * 2 - 1]);
    Lo := Nibble(AHex[I * 2]);
    if (Hi < 0) or (Lo < 0) then
    begin
      ABytes := '';
      Exit;
    end;
    ABytes[I] := AnsiChar(Hi * 16 + Lo);
  end;
  Result := True;
end;

{ Splits "pbkdf2-sha256$N$salt$hash"; False for anything else. }
function ParseStored(const AStored: TCString; out AIterations: Integer;
  out ASalt, AHash: AnsiString): Boolean;
var
  Parts: array[0..3] of AnsiString;
  Rest: AnsiString;
  I, P, N: Integer;
begin
  Result := False;
  AIterations := 0;
  ASalt := '';
  AHash := '';
  Rest := AStored;
  for I := 0 to 2 do
  begin
    P := Pos('$', Rest);
    if P = 0 then Exit;
    Parts[I] := Copy(Rest, 1, P - 1);
    Delete(Rest, 1, P);
  end;
  Parts[3] := Rest;
  if Parts[0] <> Scheme then Exit;
  if (Parts[1] = '') or (Length(Parts[1]) > 8) then Exit;
  N := 0;
  for I := 1 to Length(Parts[1]) do
  begin
    if not (Parts[1][I] in ['0'..'9']) then Exit;
    N := N * 10 + (Ord(Parts[1][I]) - Ord('0'));
  end;
  if (N < MinPasswordIterations) or (N > MaxPasswordIterations) then Exit;
  if not FromHex(Parts[2], ASalt) or (Length(ASalt) < 8) then Exit;
  if not FromHex(Parts[3], AHash) or (Length(AHash) <> HashBytes) then Exit;
  AIterations := N;
  Result := True;
end;

function HashPassword(const APassword: TCString): TCString;
var
  Salt: AnsiString;
begin
  if APassword = '' then
    raise ECryptoError.Create('An empty password cannot be hashed');
  if Length(CStrToUtf8(APassword)) > MaxPasswordBytes then
    raise ECryptoError.Create('The password is longer than ' + IntToStr(MaxPasswordBytes) +
      ' bytes');
  if (PasswordIterations < MinPasswordIterations) or
     (PasswordIterations > MaxPasswordIterations) then
    raise ECryptoError.Create('PasswordIterations is out of range');
  Salt := RandomBytes(SaltBytes);
  Result := Scheme + '$' + IntToStr(PasswordIterations) + '$' + ToHex(Salt) + '$' +
    ToHex(Pbkdf2Sha256(CStrToUtf8(APassword), Salt, PasswordIterations, HashBytes));
end;

function VerifyPassword(const APassword, AStored: TCString): Boolean;
var
  Iter: Integer;
  Salt, Hash: AnsiString;
begin
  Result := False;
  if (APassword = '') or (Length(CStrToUtf8(APassword)) > MaxPasswordBytes) or
     not ParseStored(AStored, Iter, Salt, Hash) then Exit;
  Result := SecureEquals(Hash, Pbkdf2Sha256(CStrToUtf8(APassword), Salt, Iter, HashBytes));
end;

function PasswordNeedsRehash(const AStored: TCString): Boolean;
var
  Iter: Integer;
  Salt, Hash: AnsiString;
begin
  Result := not ParseStored(AStored, Iter, Salt, Hash) or (Iter < PasswordIterations);
end;

end.
