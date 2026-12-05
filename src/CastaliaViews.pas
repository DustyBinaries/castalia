unit CastaliaViews;

{$I Castalia.inc}

{ The "View" response helper: render a Glass Bead view as the response. Kept out of
  CastaliaHttp and CastaliaGlassBead so neither depends on the other. }

interface

uses
  CastaliaStrings, CastaliaHttp, CastaliaGlassBead;

{ Renders AView (a dotted view name such as 'users.index') with AData and makes it
  the response: AStatus, content type text/html; charset=utf-8. AData is not freed
  and may be nil. Raises EGlassError when the view is missing or does not render; a
  handler that lets it escape produces a 500 (the details go to the log). }
procedure RespondView(Res: TCastaliaResponse; AEngine: TGlassEngine;
  const AView: TCString; AData: TGlassValue; AStatus: Integer = 200);

implementation

procedure RespondView(Res: TCastaliaResponse; AEngine: TGlassEngine;
  const AView: TCString; AData: TGlassValue; AStatus: Integer);
var
  Page: TCString;
begin
  { render first: when it raises, the response is left as it was }
  Page := AEngine.Render(AView, AData);
  Res.Html(AStatus, Page);
end;

end.
