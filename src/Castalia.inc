{ Castalia compatibility include - Delphi 7 and up }
{$H+}                      // string = AnsiString on D7, UnicodeString on 2009+
{$IFDEF VER150}
  {$DEFINE CASTALIA_D7}
{$ENDIF}
{$IFDEF CONDITIONALEXPRESSIONS}
  {$IF CompilerVersion >= 20.0}
    {$DEFINE CASTALIA_MODERN}  // Delphi 2009+: opt-in layer may use closures/generics
  {$IFEND}
{$ENDIF}
