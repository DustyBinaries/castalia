program CastaliaHello;

{ Hello World: the same executable runs as a console program or a Windows Service.

    CastaliaHello.exe            console (or the service, when Windows starts it)
    CastaliaHello.exe 9000       the same, on port 9000
    CastaliaHello.exe -install   register the service (elevated prompt), then
                                 "net start CastaliaHello"
    CastaliaHello.exe -uninstall }

{$APPTYPE CONSOLE}

uses
  SysUtils,
  CastaliaStrings in '..\..\src\CastaliaStrings.pas',
  CastaliaJson in '..\..\src\CastaliaJson.pas',
  CastaliaHttp in '..\..\src\CastaliaHttp.pas',
  CastaliaRouteConstraints in '..\..\src\CastaliaRouteConstraints.pas',
  CastaliaRouter in '..\..\src\CastaliaRouter.pas',
  CastaliaApp in '..\..\src\CastaliaApp.pas',
  CastaliaRouteList in '..\..\src\CastaliaRouteList.pas',
  CastaliaMultipart in '..\..\src\CastaliaMultipart.pas',
  CastaliaService in '..\..\src\CastaliaService.pas';

type
  THelloApp = class
  private
    FApp: TCastaliaApp;
    FPort: Word;
  public
    constructor Create(APort: Word);
    destructor Destroy; override;
    procedure Index(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Greet(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure UploadForm(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Upload(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Start;
    procedure Stop;
    property App: TCastaliaApp read FApp;
  end;

constructor THelloApp.Create(APort: Word);
begin
  inherited Create;
  FPort := APort;
  FApp := TCastaliaApp.Create(APort);
  FApp.Compression := True;                    { nothing secret in these pages }
  FApp.CompressMinBytes := 256;                { they are small: the default is 1024 }
  FApp.Router.Get('/', Index);
  FApp.Router.Get('/hello/:name(alpha)', Greet).Named('hello');
  FApp.Router.Get('/upload', UploadForm);
  FApp.Router.Post('/upload', Upload);
  FApp.Router.Get('/health', FApp.Health);
  FApp.MaxBodyBytes := 1024 * 1024;            { uploads here: 1 MB at most }
end;

destructor THelloApp.Destroy;
begin
  FApp.Free;
  inherited Destroy;
end;

const
  PageStyle =
    '<style>' +
    'body{font-family:system-ui,sans-serif;max-width:40rem;margin:3rem auto;' +
    'padding:0 1rem;line-height:1.5;color:#222;background:#fbfbf9}' +
    'h1{font-size:2.4rem;margin-bottom:.2rem}a{color:#0b5fa5}' +
    'code{background:#eee;padding:.1rem .3rem;border-radius:3px}' +
    'form{margin-top:1.5rem;padding:1rem;border:1px solid #ddd;border-radius:6px}' +
    'footer{margin-top:3rem;color:#777;font-size:.9rem}' +
    '</style>';

procedure THelloApp.Index(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Html(200, '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">' +
    '<title>Castalia</title>' + PageStyle + '</head><body><h1>Hello, Castalia!</h1>' +
    '<p>This page, the greeting and the upload form below are served by one small ' +
    'Delphi program that is a console app and a Windows Service at once.</p>' +
    '<ul><li><a href="' + Req.UrlFor('hello', ['name', 'World']) +
    '">/hello/World</a>: a route parameter checked by <code>:name(alpha)</code></li>' +
    '<li><a href="/upload">/upload</a>: a multipart/form-data form</li>' +
    '<li><a href="/health">/health</a>: JSON status</li></ul>' +
    '<footer>Compression is on: this page is gzipped when your browser accepts it.' +
    '</footer></body></html>');
end;

procedure THelloApp.Greet(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Text(200, 'Hello, ' + Req.Route('name') + '!');
end;

procedure THelloApp.UploadForm(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Html(200, '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">' +
    '<title>Upload</title>' + PageStyle + '</head><body><h1>Upload</h1>' +
    '<form method="post" action="/upload" enctype="multipart/form-data">' +
    '<p><label>Title <input name="title"></label></p>' +
    '<p><input type="file" name="doc"></p><p><button>Send</button></p></form>' +
    '</body></html>');
end;

procedure THelloApp.Upload(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  F: TUploadedFile;
begin
  F := Req.UploadedFile('doc');
  if (F = nil) or (F.Size = 0) then
    raise EHttpError.Create(422, 'Choose a file to upload');
  { nothing is saved: a real handler would write it under a name it generates }
  Res.Json(200, '{"title":' + JsonStr(Req.Input('title')) +
    ',"name":' + JsonStr(F.SafeFileName) + ',"type":' + JsonStr(F.ContentType) +
    ',"extension":' + JsonStr(F.Extension) + ',"bytes":' + IntToStr(F.Size) + '}');
end;

procedure THelloApp.Start;
begin
  FApp.Start;
end;

procedure THelloApp.Stop;
begin
  FApp.Stop;
end;

var
  Port: Integer;
  Hello: THelloApp;
  Host: TCastaliaServiceHost;
begin
  Port := StrToIntDef(ParamStr(1), 8080);
  Hello := THelloApp.Create(Port);
  try
    { `magister route:list` runs the app with -castalia-routes }
    if RunRouteListCommand(Hello.App.Router) then Exit;

    Host := TCastaliaServiceHost.Create('CastaliaHello', 'Castalia Hello World',
      Hello.Start, Hello.Stop);
    try
      { keep the port in an installed service (never the -install switch itself) }
      if (ParamStr(1) <> '') and (ParseServiceCommand(ParamStr(1)) = scRun) then
        Host.Arguments := ParamStr(1);
      ExitCode := Host.Run;
    finally
      Host.Free;
    end;
  finally
    Hello.Free;
  end;
end.
