unit CastaliaRouteConstraints;

{$I Castalia.inc}

{ Constraints for route parameters. Delphi 7 has no regular expressions, so
  constraints are a small set of named checks, written inline in the route pattern
  after the parameter name:

      /users/:id(int)              digits, optional leading '-'
      /users/:id(int:1..)          integer >= 1
      /pages/:n(int:1..100)        integer from 1 to 100
      /tags/:name(alpha)           letters A-Z a-z only
      /codes/:c(alnum)             letters and digits
      /posts/:slug(slug)           lowercase letters, digits and single hyphens
                                   (not at either end): "my-first-post"
      /items/:id(uuid)             8-4-4-4-12 hex digits
      /blobs/:h(hex)               hex digits
      /lang/:code(in:en,pt,es)     exactly one of the listed values (case-sensitive)
      /names/:n(len:3..20)         3 to 20 characters (bytes on Delphi 7)

  A value that fails its constraint means the route does NOT match, so the request
  falls through to the next route (usually ending in 404). All checks are ASCII
  only: a multi-byte UTF-8 character never satisfies alpha, alnum, slug or hex.
  An invalid constraint is a programming error and raises ERouteError when the
  route is registered. }

interface

uses
  Classes, SysUtils, CastaliaStrings;

type
  ERouteError = class(Exception);

  TConstraintKind = (ckInt, ckAlpha, ckAlnum, ckSlug, ckUuid, ckHex, ckIn, ckLen);

  TRouteConstraint = class
  private
    FSpec: TCString;
    FKind: TConstraintKind;
    FHasMin, FHasMax: Boolean;
    FMin, FMax: Int64;
    FItems: TStringList;
    procedure ParseRange(const ARange: string);
  public
    { ASpec such as 'int', 'int:1..100', 'in:a,b,c'. Raises ERouteError if invalid. }
    constructor Create(const ASpec: TCString);
    destructor Destroy; override;
    function Accepts(const AValue: TCString): Boolean;
    property Spec: TCString read FSpec;
  end;

implementation

function IsDigit(C: Char): Boolean;
begin
  Result := C in ['0'..'9'];
end;

function IsHex(C: Char): Boolean;
begin
  Result := C in ['0'..'9', 'a'..'f', 'A'..'F'];
end;

function ParseInt64(const S: string; out AValue: Int64): Boolean;
var
  I, Start, E: Integer;
begin
  Result := False;
  if S = '' then Exit;
  Start := 1;
  if S[1] = '-' then Start := 2;
  if Start > Length(S) then Exit;
  for I := Start to Length(S) do
    if not IsDigit(S[I]) then Exit;
  Val(S, AValue, E);          { also range-checks against Int64 }
  Result := E = 0;
end;

constructor TRouteConstraint.Create(const ASpec: TCString);
var
  Name, Arg, Rest: string;
  P: Integer;
  I: Integer;
begin
  inherited Create;
  FItems := TStringList.Create;
  FSpec := Trim(ASpec);
  P := Pos(':', FSpec);
  if P > 0 then
  begin
    Name := Copy(FSpec, 1, P - 1);
    Arg := Copy(FSpec, P + 1, MaxInt);
  end
  else
  begin
    Name := FSpec;
    Arg := '';
  end;
  Name := LowerCase(Name);

  if Name = 'int' then FKind := ckInt
  else if Name = 'alpha' then FKind := ckAlpha
  else if Name = 'alnum' then FKind := ckAlnum
  else if Name = 'slug' then FKind := ckSlug
  else if Name = 'uuid' then FKind := ckUuid
  else if Name = 'hex' then FKind := ckHex
  else if Name = 'in' then FKind := ckIn
  else if Name = 'len' then FKind := ckLen
  else
    raise ERouteError.Create('Unknown route constraint "' + FSpec + '"');

  case FKind of
    ckInt:
      if P > 0 then ParseRange(Arg);
    ckLen:
      begin
        if P = 0 then
          raise ERouteError.Create('Constraint "len" needs a range, e.g. len:3..20');
        ParseRange(Arg);
        if (FHasMin and (FMin < 0)) or (FHasMax and (FMax < 0)) then
          raise ERouteError.Create('Constraint "' + FSpec + '": length cannot be negative');
      end;
    ckIn:
      begin
        Rest := Arg;
        repeat
          P := Pos(',', Rest);
          if P = 0 then
          begin
            FItems.Add(Rest);
            Break;
          end;
          FItems.Add(Copy(Rest, 1, P - 1));
          Delete(Rest, 1, P);
        until False;
        for I := 0 to FItems.Count - 1 do
          if FItems[I] = '' then
            raise ERouteError.Create('Constraint "' + FSpec +
              '" needs a comma-separated list of values, e.g. in:en,pt');
      end;
  else
    if P > 0 then
      raise ERouteError.Create('Constraint "' + Name + '" takes no argument');
  end;
end;

destructor TRouteConstraint.Destroy;
begin
  FItems.Free;
  inherited Destroy;
end;

procedure TRouteConstraint.ParseRange(const ARange: string);
var
  P: Integer;
  A, B: string;
begin
  P := Pos('..', ARange);
  if P = 0 then
    raise ERouteError.Create('Constraint "' + FSpec + '": a range looks like 1..100, 1.. or ..100');
  A := Copy(ARange, 1, P - 1);
  B := Copy(ARange, P + 2, MaxInt);
  if (A = '') and (B = '') then
    raise ERouteError.Create('Constraint "' + FSpec + '": the range needs at least one bound');
  if A <> '' then
  begin
    FHasMin := ParseInt64(A, FMin);
    if not FHasMin then
      raise ERouteError.Create('Constraint "' + FSpec + '": "' + A + '" is not an integer');
  end;
  if B <> '' then
  begin
    FHasMax := ParseInt64(B, FMax);
    if not FHasMax then
      raise ERouteError.Create('Constraint "' + FSpec + '": "' + B + '" is not an integer');
  end;
  if FHasMin and FHasMax and (FMin > FMax) then
    raise ERouteError.Create('Constraint "' + FSpec + '": the lower bound is above the upper bound');
end;

function TRouteConstraint.Accepts(const AValue: TCString): Boolean;
var
  I: Integer;
  N: Int64;
begin
  Result := False;
  if AValue = '' then Exit;
  case FKind of
    ckInt:
      begin
        if not ParseInt64(AValue, N) then
        begin
          { digits that overflow Int64 are still "an integer" unless a range applies }
          if FHasMin or FHasMax then Exit;
          I := 1;
          if AValue[1] = '-' then I := 2;
          if I > Length(AValue) then Exit;
          for I := I to Length(AValue) do
            if not IsDigit(AValue[I]) then Exit;
          Result := True;
          Exit;
        end;
        if FHasMin and (N < FMin) then Exit;
        if FHasMax and (N > FMax) then Exit;
        Result := True;
      end;
    ckAlpha:
      begin
        for I := 1 to Length(AValue) do
          if not (AValue[I] in ['a'..'z', 'A'..'Z']) then Exit;
        Result := True;
      end;
    ckAlnum:
      begin
        for I := 1 to Length(AValue) do
          if not (AValue[I] in ['a'..'z', 'A'..'Z', '0'..'9']) then Exit;
        Result := True;
      end;
    ckSlug:
      begin
        if (AValue[1] = '-') or (AValue[Length(AValue)] = '-') then Exit;
        for I := 1 to Length(AValue) do
        begin
          if not (AValue[I] in ['a'..'z', '0'..'9', '-']) then Exit;
          if (AValue[I] = '-') and (I > 1) and (AValue[I - 1] = '-') then Exit;
        end;
        Result := True;
      end;
    ckUuid:
      begin
        if Length(AValue) <> 36 then Exit;
        for I := 1 to 36 do
          if I in [9, 14, 19, 24] then
          begin
            if AValue[I] <> '-' then Exit;
          end
          else if not IsHex(AValue[I]) then Exit;
        Result := True;
      end;
    ckHex:
      begin
        for I := 1 to Length(AValue) do
          if not IsHex(AValue[I]) then Exit;
        Result := True;
      end;
    ckIn:
      for I := 0 to FItems.Count - 1 do
        if FItems[I] = AValue then      { exact: TStringList.IndexOf ignores case }
        begin
          Result := True;
          Exit;
        end;
    ckLen:
      begin
        if FHasMin and (Length(AValue) < FMin) then Exit;
        if FHasMax and (Length(AValue) > FMax) then Exit;
        Result := True;
      end;
  end;
end;

end.
