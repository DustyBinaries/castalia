unit CastaliaCrypto;

{$I Castalia.inc}

{ Small cryptographic helpers, written in plain Pascal because Delphi 7 ships none
  and Indy's SHA-256 needs OpenSSL on older revisions.

    Sha256Raw / HmacSha256Raw   binary digests (32 raw bytes in a string)
    Sha256Hex / HmacSha256Hex   the same as lowercase hex
    SecureEquals                comparison that does not leak WHERE strings differ
    RandomBytes / RandomHex     cryptographically secure random (Windows
                                RtlGenRandom); raises if the OS cannot supply it,
                                it NEVER falls back to Random()

  Everything works on raw bytes: pass TUtf8Bytes (CStrToUtf8) for text. These
  functions are for signing and tokens, not for storing passwords (a password hash
  must be slow and salted; that belongs to the authentication phase). }

interface

uses
  SysUtils;

type
  ECryptoError = class(Exception);

function Sha256Raw(const AData: AnsiString): AnsiString;
function Sha256Hex(const AData: AnsiString): AnsiString;
function HmacSha256Raw(const AKey, AData: AnsiString): AnsiString;
function HmacSha256Hex(const AKey, AData: AnsiString): AnsiString;
{ PBKDF2-HMAC-SHA256 (RFC 8018), raw output of ALength bytes. Slow on purpose: use it
  through CastaliaPassword, which adds the salt, the stored format and the cost policy. }
function Pbkdf2Sha256(const APassword, ASalt: AnsiString; AIterations, ALength: Integer): AnsiString;
function ToHex(const ABytes: AnsiString): AnsiString;

{ True when both strings are equal. Time depends on the length only, so a signature
  check does not tell an attacker how many leading characters were right. }
function SecureEquals(const A, B: AnsiString): Boolean;

function RandomBytes(ACount: Integer): AnsiString;
function RandomHex(AByteCount: Integer): AnsiString;

implementation

uses
  Windows;

{ RtlGenRandom, exported by advapi32 as SystemFunction036 }
function SystemFunction036(ABuffer: Pointer; ALength: LongWord): ByteBool;
  stdcall; external 'advapi32.dll' name 'SystemFunction036';

{$Q-}   { SHA-256 is modulo 2^32 arithmetic: overflow must wrap }
{$R-}

const
  K: array[0..63] of Cardinal = (
    $428A2F98, $71374491, $B5C0FBCF, $E9B5DBA5, $3956C25B, $59F111F1, $923F82A4, $AB1C5ED5,
    $D807AA98, $12835B01, $243185BE, $550C7DC3, $72BE5D74, $80DEB1FE, $9BDC06A7, $C19BF174,
    $E49B69C1, $EFBE4786, $0FC19DC6, $240CA1CC, $2DE92C6F, $4A7484AA, $5CB0A9DC, $76F988DA,
    $983E5152, $A831C66D, $B00327C8, $BF597FC7, $C6E00BF3, $D5A79147, $06CA6351, $14292967,
    $27B70A85, $2E1B2138, $4D2C6DFC, $53380D13, $650A7354, $766A0ABB, $81C2C92E, $92722C85,
    $A2BFE8A1, $A81A664B, $C24B8B70, $C76C51A3, $D192E819, $D6990624, $F40E3585, $106AA070,
    $19A4C116, $1E376C08, $2748774C, $34B0BCB5, $391C0CB3, $4ED8AA4A, $5B9CCA4F, $682E6FF3,
    $748F82EE, $78A5636F, $84C87814, $8CC70208, $90BEFFFA, $A4506CEB, $BEF9A3F7, $C67178F2);

function RotR(X: Cardinal; N: Integer): Cardinal;
begin
  Result := (X shr N) or (X shl (32 - N));
end;

type
  TSha256State = array[0..7] of Cardinal;
  TSha256Words = array[0..63] of Cardinal;     { [0..15] is the block, the rest is scratch }

{ One compression round over the block already loaded in W[0..15]. }
procedure CompressWords(var H: array of Cardinal; var W: TSha256Words);
var
  I: Integer;
  A, B, C, D, E, F, G, HH, S0, S1, T1, T2, Ch, Maj: Cardinal;
begin
  for I := 16 to 63 do
  begin
    S0 := RotR(W[I - 15], 7) xor RotR(W[I - 15], 18) xor (W[I - 15] shr 3);
    S1 := RotR(W[I - 2], 17) xor RotR(W[I - 2], 19) xor (W[I - 2] shr 10);
    W[I] := W[I - 16] + S0 + W[I - 7] + S1;
  end;
  A := H[0]; B := H[1]; C := H[2]; D := H[3];
  E := H[4]; F := H[5]; G := H[6]; HH := H[7];
  for I := 0 to 63 do
  begin
    S1 := RotR(E, 6) xor RotR(E, 11) xor RotR(E, 25);
    Ch := (E and F) xor ((not E) and G);
    T1 := HH + S1 + Ch + K[I] + W[I];
    S0 := RotR(A, 2) xor RotR(A, 13) xor RotR(A, 22);
    Maj := (A and B) xor (A and C) xor (B and C);
    T2 := S0 + Maj;
    HH := G; G := F; F := E; E := D + T1;
    D := C; C := B; B := A; A := T1 + T2;
  end;
  H[0] := H[0] + A; H[1] := H[1] + B; H[2] := H[2] + C; H[3] := H[3] + D;
  H[4] := H[4] + E; H[5] := H[5] + F; H[6] := H[6] + G; H[7] := H[7] + HH;
end;

procedure Compress(var H: array of Cardinal; const ABlock: AnsiString; AOffset: Integer);
var
  W: TSha256Words;
  I: Integer;
begin
  for I := 0 to 15 do
    W[I] := (Cardinal(Ord(ABlock[AOffset + I * 4])) shl 24) or
            (Cardinal(Ord(ABlock[AOffset + I * 4 + 1])) shl 16) or
            (Cardinal(Ord(ABlock[AOffset + I * 4 + 2])) shl 8) or
            Cardinal(Ord(ABlock[AOffset + I * 4 + 3]));
  CompressWords(H, W);
end;

function Sha256Raw(const AData: AnsiString): AnsiString;
var
  H: array[0..7] of Cardinal;
  Msg: AnsiString;
  Len, PadLen, I: Integer;
  BitLen: Int64;
begin
  H[0] := $6A09E667; H[1] := $BB67AE85; H[2] := $3C6EF372; H[3] := $A54FF53A;
  H[4] := $510E527F; H[5] := $9B05688C; H[6] := $1F83D9AB; H[7] := $5BE0CD19;
  Len := Length(AData);
  { message + 0x80 + zeros + 64-bit big-endian bit length, a multiple of 64 bytes }
  PadLen := 64 - ((Len + 9) mod 64);
  if PadLen = 64 then PadLen := 0;
  SetLength(Msg, Len + 9 + PadLen);
  if Len > 0 then Move(AData[1], Msg[1], Len);
  Msg[Len + 1] := #$80;
  for I := Len + 2 to Length(Msg) - 8 do Msg[I] := #0;
  BitLen := Int64(Len) * 8;
  for I := 0 to 7 do
    Msg[Length(Msg) - I] := Char(Byte((BitLen shr (8 * I)) and $FF));
  I := 1;
  while I <= Length(Msg) do
  begin
    Compress(H, Msg, I);
    Inc(I, 64);
  end;
  SetLength(Result, 32);
  for I := 0 to 7 do
  begin
    Result[I * 4 + 1] := Char(Byte(H[I] shr 24));
    Result[I * 4 + 2] := Char(Byte(H[I] shr 16));
    Result[I * 4 + 3] := Char(Byte(H[I] shr 8));
    Result[I * 4 + 4] := Char(Byte(H[I]));
  end;
end;

function ToHex(const ABytes: AnsiString): AnsiString;
const
  Digits: array[0..15] of Char = '0123456789abcdef';
var
  I: Integer;
begin
  SetLength(Result, Length(ABytes) * 2);
  for I := 1 to Length(ABytes) do
  begin
    Result[I * 2 - 1] := Digits[Ord(ABytes[I]) shr 4];
    Result[I * 2] := Digits[Ord(ABytes[I]) and $0F];
  end;
end;

function Sha256Hex(const AData: AnsiString): AnsiString;
begin
  Result := ToHex(Sha256Raw(AData));
end;

function HmacSha256Raw(const AKey, AData: AnsiString): AnsiString;
var
  Key, Inner, Outer: AnsiString;
  I: Integer;
begin
  Key := AKey;
  if Length(Key) > 64 then Key := Sha256Raw(Key);
  SetLength(Inner, 64);
  SetLength(Outer, 64);
  for I := 1 to 64 do
  begin
    if I <= Length(Key) then
    begin
      Inner[I] := Char(Byte(Ord(Key[I]) xor $36));
      Outer[I] := Char(Byte(Ord(Key[I]) xor $5C));
    end
    else
    begin
      Inner[I] := #$36;
      Outer[I] := #$5C;
    end;
  end;
  Result := Sha256Raw(Outer + Sha256Raw(Inner + AData));
end;

function HmacSha256Hex(const AKey, AData: AnsiString): AnsiString;
begin
  Result := ToHex(HmacSha256Raw(AKey, AData));
end;

{ PBKDF2-HMAC-SHA256. The two HMAC pad blocks (key xor $36 / $5C) are hashed ONCE into
  midstates; each iteration is then exactly two compressions on words, with no string
  work. That is several times faster than calling HmacSha256Raw per round, which matters
  because the cost parameter is what protects stolen hashes. }
function Pbkdf2Sha256(const APassword, ASalt: AnsiString; AIterations, ALength: Integer): AnsiString;
var
  Key, Pad, Index, U1, Digest: AnsiString;
  InnerState, OuterState, H: TSha256State;
  W: TSha256Words;
  U, T: array[0..7] of Cardinal;
  Block, I, J, N: Integer;

  procedure InitState(var AState: TSha256State);
  begin
    AState[0] := $6A09E667; AState[1] := $BB67AE85; AState[2] := $3C6EF372;
    AState[3] := $A54FF53A; AState[4] := $510E527F; AState[5] := $9B05688C;
    AState[6] := $1F83D9AB; AState[7] := $5BE0CD19;
  end;

  { the state after hashing one key-xor-pad block }
  procedure PadState(AXor: Byte; var AState: TSha256State);
  var
    K: Integer;
  begin
    SetLength(Pad, 64);
    for K := 1 to 64 do
      if K <= Length(Key) then
        Pad[K] := AnsiChar(Byte(Ord(Key[K]) xor AXor))
      else
        Pad[K] := AnsiChar(AXor);
    InitState(AState);
    Compress(AState, Pad, 1);
  end;

  { W[0..15] := the 8 words, then SHA-256 padding for a message of 64 + 32 bytes }
  procedure LoadDigestBlock(const AWords: TSha256State);
  var
    K: Integer;
  begin
    for K := 0 to 7 do W[K] := AWords[K];
    W[8] := $80000000;
    for K := 9 to 14 do W[K] := 0;
    W[15] := (64 + 32) * 8;
  end;

begin
  if (AIterations < 1) or (ALength < 1) then
    raise ECryptoError.Create('PBKDF2 needs a positive iteration count and length');
  Key := APassword;
  if Length(Key) > 64 then Key := Sha256Raw(Key);
  PadState($36, InnerState);
  PadState($5C, OuterState);
  Result := '';
  Block := 1;
  while Length(Result) < ALength do
  begin
    SetLength(Index, 4);                      { INT(i), big-endian }
    Index[1] := AnsiChar((Block shr 24) and $FF);
    Index[2] := AnsiChar((Block shr 16) and $FF);
    Index[3] := AnsiChar((Block shr 8) and $FF);
    Index[4] := AnsiChar(Block and $FF);
    U1 := HmacSha256Raw(APassword, ASalt + Index);      { U1: once per block, any length }
    for I := 0 to 7 do
    begin
      U[I] := (Cardinal(Ord(U1[I * 4 + 1])) shl 24) or (Cardinal(Ord(U1[I * 4 + 2])) shl 16) or
              (Cardinal(Ord(U1[I * 4 + 3])) shl 8) or Cardinal(Ord(U1[I * 4 + 4]));
      T[I] := U[I];
    end;
    for N := 2 to AIterations do
    begin
      H := InnerState;                        { inner hash of U }
      LoadDigestBlock(TSha256State(U));
      CompressWords(H, W);
      LoadDigestBlock(H);                     { outer hash of the inner digest }
      H := OuterState;
      CompressWords(H, W);
      for J := 0 to 7 do
      begin
        U[J] := H[J];
        T[J] := T[J] xor H[J];
      end;
    end;
    SetLength(Digest, 32);
    for I := 0 to 7 do
    begin
      Digest[I * 4 + 1] := AnsiChar(Byte(T[I] shr 24));
      Digest[I * 4 + 2] := AnsiChar(Byte(T[I] shr 16));
      Digest[I * 4 + 3] := AnsiChar(Byte(T[I] shr 8));
      Digest[I * 4 + 4] := AnsiChar(Byte(T[I]));
    end;
    Result := Result + Digest;
    Inc(Block);
  end;
  SetLength(Result, ALength);
end;

function SecureEquals(const A, B: AnsiString): Boolean;
var
  I: Integer;
  Diff: Integer;
begin
  Diff := Length(A) xor Length(B);
  for I := 1 to Length(A) do
    if I <= Length(B) then
      Diff := Diff or (Ord(A[I]) xor Ord(B[I]))
    else
      Diff := Diff or 1;
  Result := Diff = 0;
end;

function RandomBytes(ACount: Integer): AnsiString;
begin
  if ACount < 0 then
    raise ECryptoError.Create('RandomBytes: negative count');
  SetLength(Result, ACount);
  if ACount = 0 then Exit;
  if not SystemFunction036(@Result[1], ACount) then
    raise ECryptoError.Create('The operating system could not supply random bytes');
end;

function RandomHex(AByteCount: Integer): AnsiString;
begin
  Result := ToHex(RandomBytes(AByteCount));
end;

end.
