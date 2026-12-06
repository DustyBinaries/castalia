unit CastaliaDataFake;

{$I Castalia.inc}

{ A database-free IConnection for tests: records every statement with its
  parameters and answers queries from rows you queued. Keep the connection alive
  while any transaction made from it exists. }

interface

uses
  SysUtils, Classes, Contnrs, Variants, CastaliaStrings, CastaliaData;

type
  TFakeConnection = class(TInterfacedObject, IConnection)
  private
    FDialect: TDialect;
    FSqlLog: TStringList;
    FParamLog: array of TVariantArray;
    FQueue: TObjectList;          { of TCastaliaRows, answered in order }
    FOpen: Boolean;
    FCommits: Integer;
    FRollbacks: Integer;
    FAffected: Integer;
    procedure Record_(const ASql: TCString; const AParams: array of Variant);
    function GetLastSql: TCString;
    function GetLastParams: TVariantArray;
    function GetStatementCount: Integer;
  public
    constructor Create(ADialect: TDialect = dFirebird);
    destructor Destroy; override;

    { The next Query call returns these rows (taken over); without one it returns none. }
    procedure Enqueue(ARows: TCastaliaRows);
    { Convenience: queue one row made of Name,Value pairs. }
    procedure EnqueueRow(const APairs: array of Variant);

    function Dialect: TDialect;
    function Query(const ASql: TCString; const AParams: array of Variant): IResultSet;
    function Execute(const ASql: TCString; const AParams: array of Variant): Integer;
    function BeginTransaction: ITransaction;
    function InTransaction: Boolean;

    procedure Finished(ACommitted: Boolean);     { called by the transaction }

    property LastSql: TCString read GetLastSql;
    property LastParams: TVariantArray read GetLastParams;
    property StatementCount: Integer read GetStatementCount;
    function SqlAt(AIndex: Integer): TCString;
    function ParamsAt(AIndex: Integer): TVariantArray;
    { What Execute reports as rows affected. }
    property Affected: Integer read FAffected write FAffected;
    property Commits: Integer read FCommits;
    property Rollbacks: Integer read FRollbacks;
  end;

implementation

type
  TFakeTransaction = class(TInterfacedObject, ITransaction)
  private
    FOwner: TFakeConnection;
    FDone: Boolean;
  public
    constructor Create(AOwner: TFakeConnection);
    destructor Destroy; override;
    procedure Commit;
    procedure Rollback;
  end;

constructor TFakeTransaction.Create(AOwner: TFakeConnection);
begin
  inherited Create;
  FOwner := AOwner;
end;

destructor TFakeTransaction.Destroy;
begin
  if not FDone then Rollback;
  inherited;
end;

procedure TFakeTransaction.Commit;
begin
  if FDone then raise EDataError.Create('Transaction already finished');
  FDone := True;
  FOwner.Finished(True);
end;

procedure TFakeTransaction.Rollback;
begin
  if FDone then raise EDataError.Create('Transaction already finished');
  FDone := True;
  FOwner.Finished(False);
end;

{ ---- TFakeConnection ---- }

constructor TFakeConnection.Create(ADialect: TDialect);
begin
  inherited Create;
  FDialect := ADialect;
  FSqlLog := TStringList.Create;
  FQueue := TObjectList.Create(True);
end;

destructor TFakeConnection.Destroy;
begin
  FQueue.Free;
  FSqlLog.Free;
  inherited;
end;

procedure TFakeConnection.Record_(const ASql: TCString; const AParams: array of Variant);
var
  I, N: Integer;
begin
  FSqlLog.Add(ASql);
  N := FSqlLog.Count;
  SetLength(FParamLog, N);
  SetLength(FParamLog[N - 1], Length(AParams));
  for I := 0 to High(AParams) do
    FParamLog[N - 1][I] := AParams[I];
end;

procedure TFakeConnection.Enqueue(ARows: TCastaliaRows);
begin
  FQueue.Add(ARows);
end;

procedure TFakeConnection.EnqueueRow(const APairs: array of Variant);
var
  Rows: TCastaliaRows;
  Row: TCastaliaRow;
  I: Integer;
begin
  Rows := TCastaliaRows.Create;
  Row := TCastaliaRow.Create;
  Rows.Add(Row);
  I := 0;
  while I < High(APairs) do
  begin
    Row.Add(VarToStr(APairs[I]), APairs[I + 1]);
    Inc(I, 2);
  end;
  Enqueue(Rows);
end;

function TFakeConnection.Dialect: TDialect;
begin
  Result := FDialect;
end;

function TFakeConnection.Query(const ASql: TCString;
  const AParams: array of Variant): IResultSet;
var
  Rows: TCastaliaRows;
begin
  Record_(ASql, AParams);
  if FQueue.Count > 0 then
    Rows := TCastaliaRows(FQueue.Extract(FQueue[0]))
  else
    Rows := nil;
  Result := TRowsResultSet.Create(Rows);
end;

function TFakeConnection.Execute(const ASql: TCString;
  const AParams: array of Variant): Integer;
begin
  Record_(ASql, AParams);
  Result := FAffected;
end;

function TFakeConnection.BeginTransaction: ITransaction;
begin
  if FOpen then raise EDataError.Create('A transaction is already open');
  FOpen := True;
  Result := TFakeTransaction.Create(Self);
end;

function TFakeConnection.InTransaction: Boolean;
begin
  Result := FOpen;
end;

procedure TFakeConnection.Finished(ACommitted: Boolean);
begin
  FOpen := False;
  if ACommitted then Inc(FCommits) else Inc(FRollbacks);
end;

function TFakeConnection.GetLastSql: TCString;
begin
  if FSqlLog.Count = 0 then Result := '' else Result := FSqlLog[FSqlLog.Count - 1];
end;

function TFakeConnection.GetLastParams: TVariantArray;
begin
  if FSqlLog.Count = 0 then
    SetLength(Result, 0)
  else
    Result := FParamLog[FSqlLog.Count - 1];
end;

function TFakeConnection.GetStatementCount: Integer;
begin
  Result := FSqlLog.Count;
end;

function TFakeConnection.SqlAt(AIndex: Integer): TCString;
begin
  Result := FSqlLog[AIndex];
end;

function TFakeConnection.ParamsAt(AIndex: Integer): TVariantArray;
begin
  Result := FParamLog[AIndex];
end;

end.
