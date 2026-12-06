unit CastaliaDatabase;

{$I Castalia.inc}

{ Connection factory: one IConnection per request (see docs/data.md).

  Register once at startup, before App.Start:

      AddDatabase(App.Container, MyApp.OpenDb);          // any function: IConnection of object

  (or AddZeosDatabase(App.Container, Config) from CastaliaDataZeos). IConnection is a
  scoped service: it is opened on the first Database(...) call of a request, so
  requests that never touch the database never connect, and it is released (and the
  connection closed) when the request's scope ends. A connection is not thread safe;
  never keep one beyond the request.

  In a controller:   Db := Database(Req.Scope);  rows := Table(Db, 'posts').Get; }

interface

uses
  SysUtils, CastaliaContainer, CastaliaData;

type
  { How to open a new connection. }
  TConnectFunc = function: IConnection of object;

  IConnectionFactory = interface
    ['{4B1F6C2E-8D37-4E95-A1B0-5C3D7E9F2A84}']
    function Open: IConnection;
  end;

  { Base factory. Override Open, or use AddDatabase with a TConnectFunc. }
  TConnectionFactory = class(TInterfacedObject, IConnectionFactory)
  public
    function Open: IConnection; virtual; abstract;
    { The scoped-service factory the container calls. }
    function MakeScoped(AResolver: TCastaliaResolver): IInterface;
  end;

  { Registers AFactory (the container keeps it alive) and IConnection as scoped. }
  procedure UseDatabase(AContainer: TCastaliaContainer; AFactory: TConnectionFactory);

  { Convenience: a factory around a method. }
  procedure AddDatabase(AContainer: TCastaliaContainer; AConnect: TConnectFunc);

  { The request's connection (AResolver is Req.Scope). Raises EServiceError without a
    scope and EServiceNotFound when no database was registered. }
  function Database(AResolver: TCastaliaResolver): IConnection;

implementation

type
  TProcConnectionFactory = class(TConnectionFactory)
  private
    FConnect: TConnectFunc;
  public
    constructor Create(AConnect: TConnectFunc);
    function Open: IConnection; override;
  end;

function TConnectionFactory.MakeScoped(AResolver: TCastaliaResolver): IInterface;
begin
  Result := Open;
  if Result = nil then
    raise EDataError.Create('The connection factory returned no connection');
end;

procedure UseDatabase(AContainer: TCastaliaContainer; AFactory: TConnectionFactory);
begin
  AContainer.AddInstance(IConnectionFactory, AFactory);   { the container now owns it }
  AContainer.AddScoped(IConnection, AFactory.MakeScoped);
end;

constructor TProcConnectionFactory.Create(AConnect: TConnectFunc);
begin
  inherited Create;
  FConnect := AConnect;
end;

function TProcConnectionFactory.Open: IConnection;
begin
  Result := FConnect;
end;

procedure AddDatabase(AContainer: TCastaliaContainer; AConnect: TConnectFunc);
begin
  if not Assigned(AConnect) then
    raise EDataError.Create('AddDatabase needs a connect function');
  UseDatabase(AContainer, TProcConnectionFactory.Create(AConnect));
end;

function Database(AResolver: TCastaliaResolver): IConnection;
begin
  if AResolver = nil then
    raise EServiceError.Create('Database needs the request scope (Req.Scope)');
  AResolver.Require(IConnection, Result);
end;

end.
