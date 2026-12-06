unit BlogPost;

{ The blog's one model. The table is "posts" (TPost -> posts); the published
  properties are the columns and what the views read. Date is read-only, so it is
  not a column: it exists for the templates. }

interface

uses
  SysUtils, CastaliaStrings, CastaliaModel;

type
  TPost = class(TCastaliaModel)
  private
    FId: Integer;
    FSlug: TCString;
    FTitle: TCString;
    FBody: TCString;
    FPublished: Boolean;
    FCreatedAt: TDateTime;
    function GetDate: TCString;
  published
    property Id: Integer read FId write FId;
    property Slug: TCString read FSlug write FSlug;
    property Title: TCString read FTitle write FTitle;
    property Body: TCString read FBody write FBody;
    property Published: Boolean read FPublished write FPublished;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property Date: TCString read GetDate;
  end;

implementation

function TPost.GetDate: TCString;
begin
  if FCreatedAt = 0 then
    Result := ''
  else
    Result := FormatDateTime('yyyy-mm-dd', FCreatedAt);
end;

end.
