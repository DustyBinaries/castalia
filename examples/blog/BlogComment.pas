unit BlogComment;

{ A reader's comment on a post (table "comments"). PostId is the foreign key, so
  Post.HasMany(Db, TComment) lists a post's comments and Comment.BelongsTo(Db, TPost)
  finds its post. Date is read-only: it is for the templates, not a column. }

interface

uses
  SysUtils, CastaliaStrings, CastaliaModel;

type
  TComment = class(TCastaliaModel)
  private
    FId: Integer;
    FPostId: Integer;
    FAuthor: TCString;
    FBody: TCString;
    FCreatedAt: TDateTime;
    function GetDate: TCString;
  published
    property Id: Integer read FId write FId;
    property PostId: Integer read FPostId write FPostId;
    property Author: TCString read FAuthor write FAuthor;
    property Body: TCString read FBody write FBody;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property Date: TCString read GetDate;
  end;

implementation

function TComment.GetDate: TCString;
begin
  if FCreatedAt = 0 then
    Result := ''
  else
    Result := FormatDateTime('yyyy-mm-dd', FCreatedAt);
end;

end.
