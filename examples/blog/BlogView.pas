unit BlogView;

{ Renders the blog's pages. A service (IBlogView) so controllers, which are created
  per request with no constructor arguments, can get it from Req.Scope.

  Every page gets "authed" (is someone signed in). Render also adds "csrf" and
  "csrf_field" for forms and marks the page no-store; it touches the session, so it is
  for the admin and login pages. RenderPublic leaves the session alone, so a visitor
  who only reads gets no cookie and the page can be cached. }

interface

uses
  SysUtils, CastaliaStrings, CastaliaHttp, CastaliaGlassBead, CastaliaViews,
  CastaliaCsrf, CastaliaAuth;

type
  IBlogView = interface
    ['{6D2A9F41-7B38-4C15-8E0A-3F1B5D7C9E22}']
    procedure Render(Req: TCastaliaRequest; Res: TCastaliaResponse; AStatus: Integer;
      const AView: TCString; AData: TGlassValue);
    procedure RenderPublic(Req: TCastaliaRequest; Res: TCastaliaResponse; AStatus: Integer;
      const AView: TCString; AData: TGlassValue);
  end;

  TBlogView = class(TInterfacedObject, IBlogView)
  private
    FViews: TGlassEngine;
    FCsrf: TCsrfProtection;
    FAuth: TCastaliaAuth;
  public
    { None of the three is owned; all must outlive the service. }
    constructor Create(AViews: TGlassEngine; ACsrf: TCsrfProtection; AAuth: TCastaliaAuth);
    procedure Render(Req: TCastaliaRequest; Res: TCastaliaResponse; AStatus: Integer;
      const AView: TCString; AData: TGlassValue);
    procedure RenderPublic(Req: TCastaliaRequest; Res: TCastaliaResponse; AStatus: Integer;
      const AView: TCString; AData: TGlassValue);
  end;

implementation

constructor TBlogView.Create(AViews: TGlassEngine; ACsrf: TCsrfProtection;
  AAuth: TCastaliaAuth);
begin
  inherited Create;
  FViews := AViews;
  FCsrf := ACsrf;
  FAuth := AAuth;
end;

procedure TBlogView.Render(Req: TCastaliaRequest; Res: TCastaliaResponse;
  AStatus: Integer; const AView: TCString; AData: TGlassValue);
begin
  AData.SetBool('authed', FAuth.IsAuthenticated(Req));
  AData.SetStr('csrf', FCsrf.Token(Req));
  AData.SetStr('csrf_field', FCsrf.HiddenField(Req));
  RespondView(Res, FViews, AView, AData, AStatus);
  Res.SetHeader('Cache-Control', 'no-store');
end;

procedure TBlogView.RenderPublic(Req: TCastaliaRequest; Res: TCastaliaResponse;
  AStatus: Integer; const AView: TCString; AData: TGlassValue);
begin
  AData.SetBool('authed', FAuth.IsAuthenticated(Req));
  RespondView(Res, FViews, AView, AData, AStatus);
end;

end.
