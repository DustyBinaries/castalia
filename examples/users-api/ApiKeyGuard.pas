unit ApiKeyGuard;

interface

uses
  SysUtils, CastaliaHttp, CastaliaRouter;

type
  { Middleware: reads are public, anything that mutates needs X-API-Key. }
  TApiKeyGuard = class
  private
    FKey: string;
  public
    constructor Create(const AKey: string);
    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
      var Proceed: Boolean);
  end;

implementation

constructor TApiKeyGuard.Create(const AKey: string);
begin
  inherited Create;
  FKey := AKey;
end;

procedure TApiKeyGuard.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
begin
  if (Req.Method = 'GET') or (Req.Method = 'HEAD') or (Req.Method = 'OPTIONS') then
    Exit;
  if Req.Header('X-API-Key') <> FKey then
  begin
    Res.Error(401, 'Missing or invalid API key');
    Proceed := False;
  end;
end;

end.
