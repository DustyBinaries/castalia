program CastaliaTests;

{ Console DUnit runner. Exit code 0 = all passed, 1 = failures/errors. }

{$APPTYPE CONSOLE}

uses
  {$IFDEF LEAKCHECK}FastMM4,{$ENDIF}
  SysUtils,
  TestFramework,
  TextTestRunner,
  TestCastaliaStrings in 'TestCastaliaStrings.pas',
  TestCastaliaQuery in 'TestCastaliaQuery.pas',
  TestCastaliaModel in 'TestCastaliaModel.pas',
  TestCastaliaSeed in 'TestCastaliaSeed.pas',
  TestCastaliaDates in 'TestCastaliaDates.pas',
  CastaliaDates in '..\src\CastaliaDates.pas',
  TestCastaliaServices in 'TestCastaliaServices.pas',
  TestCastaliaQueue in 'TestCastaliaQueue.pas',
  TestCastaliaLog in 'TestCastaliaLog.pas',
  TestCastaliaMetrics in 'TestCastaliaMetrics.pas',
  TestCastaliaAppOps in 'TestCastaliaAppOps.pas',
  TestMetricsMuse in 'TestMetricsMuse.pas',
  TestCastaliaTls in 'TestCastaliaTls.pas',
  TestCastaliaSecurity in 'TestCastaliaSecurity.pas',
  TestCastaliaMuse in 'TestCastaliaMuse.pas',
  TestCastaliaMail in 'TestCastaliaMail.pas',
  TestCastaliaMailSmtp in 'TestCastaliaMailSmtp.pas',
  TestCastaliaDatabase in 'TestCastaliaDatabase.pas',
  TestCastaliaSchema in 'TestCastaliaSchema.pas',
  TestBlog in 'TestBlog.pas',
  BlogText in '..\examples\blog\BlogText.pas',
  BlogView in '..\examples\blog\BlogView.pas',
  BlogAuth in '..\examples\blog\BlogAuth.pas',
  BlogPost in '..\examples\blog\BlogPost.pas',
  BlogComment in '..\examples\blog\BlogComment.pas',
  BlogController in '..\examples\blog\BlogController.pas',
  TestCastaliaPipeline in 'TestCastaliaPipeline.pas',
  TestCastaliaUploads in 'TestCastaliaUploads.pas',
  TestCastaliaServer in 'TestCastaliaServer.pas',
  TestCastaliaSession in 'TestCastaliaSession.pas',
  TestCastaliaAuth in 'TestCastaliaAuth.pas',
  TestCastaliaValidation in 'TestCastaliaValidation.pas',
  TestCastaliaController in 'TestCastaliaController.pas',
  TestCastaliaRouteFeatures in 'TestCastaliaRouteFeatures.pas',
  TestCastaliaStatic in 'TestCastaliaStatic.pas',
  TestCastaliaApp in 'TestCastaliaApp.pas',
  TestCastaliaContainer in 'TestCastaliaContainer.pas',
  TestCastaliaConfig in 'TestCastaliaConfig.pas',
  TestCastaliaJson in 'TestCastaliaJson.pas',
  TestCastaliaRouter in 'TestCastaliaRouter.pas',
  TestCastaliaHttp in 'TestCastaliaHttp.pas',
  TestUsersApi in 'TestUsersApi.pas',
  TestMagister in 'TestMagister.pas',
  CastaliaRouteList in '..\src\CastaliaRouteList.pas',
  CastaliaVersion in '..\src\CastaliaVersion.pas',
  MagisterGenerators in '..\magister\MagisterGenerators.pas',
  MagisterProject in '..\magister\MagisterProject.pas',
  MagisterCommands in '..\magister\MagisterCommands.pas',
  TestGlassBead in 'TestGlassBead.pas',
  TestGlassViews in 'TestGlassViews.pas',
  TestTodoApp in 'TestTodoApp.pas',
  TodoStore in '..\examples\todo-app\TodoStore.pas',
  TodoController in '..\examples\todo-app\TodoController.pas',
  TodoAuth in '..\examples\todo-app\TodoAuth.pas',
  TodoPages in '..\examples\todo-app\TodoPages.pas',
  UserController in '..\examples\users-api\UserController.pas',
  ApiKeyGuard in '..\examples\users-api\ApiKeyGuard.pas';

var
  R: TTestResult;
begin
  R := TextTestRunner.RunRegisteredTests;
  try
    if not R.WasSuccessful then Halt(1);
  finally
    R.Free;
  end;
end.
