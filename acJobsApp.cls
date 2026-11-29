VERSION 1.0 CLASS
BEGIN
  MultiUse = -1  'True
END
Attribute VB_Name = "acJobsApp"
Attribute VB_GlobalNameSpace = False
Attribute VB_Creatable = False
Attribute VB_PredeclaredId = False
Attribute VB_Exposed = False
'==============================================================================
' acJobsApp.cls - Orchestratore per applicazioni ntJobsApp (port VBA di acJobsApp.py)
' Per MS Access. Zero riferimenti richiesti (Dictionary via late binding).
' Nota: i file .ini/.end sono letti/scritti in ANSI (istruzioni Open native).
' Uso tipico (vedi test_acJobsApp.bas):
'   Dim j As New acJobsApp
'   Dim sRes As String: sRes = j.Start("C:\dati\lavoro.ini")
'   If sRes <> "" Then j.End sRes Else j.End j.Run("TestCb_Job")
' Nomi: Return() e' parola riservata (GoSub...Return), quindi qui si chiama JobReturn().
' End() restituisce il codice di uscita (0/1/2) invece di chiudere Access.
'==============================================================================
Option Explicit

#If VBA7 Then
    Private Declare PtrSafe Sub Sleep Lib "kernel32" (ByVal dwMilliseconds As Long)
#Else
    Private Declare Sub Sleep Lib "kernel32" (ByVal dwMilliseconds As Long)
#End If

Public Const NTJOBSAPP_VER As String = "2024102412" ' YYYYMMDDHH (statico)
Private Const NTJ_MAX_STEPS As Long = 100000 ' salvaguardia runtime anti loop infinito

'--- Stato istanza ---
Private pJobIni As String
Private pUser As String
Private pUsg As String
Private pErrExit As Boolean
Private pName As String
Private pTsStart As String
Private pType As String
Private pLogFile As String
Private pCommand As String
Private pDictJob As Object      ' Scripting.Dictionary (job corrente)
Private pDictJobs As Object     ' Scripting.Dictionary di Dictionary (sezione -> job)
Private pJobEnd As String
Private pDictExec As Object     ' Scripting.Dictionary (sID -> Dictionary INI/END/SCRIPT/TS)
Private pLog As String          ' percorso file di log ("" = solo Immediate)

'==============================================================================
' Costruttore
'==============================================================================
Private Sub Class_Initialize()
    Set pDictJobs = CreateObject("Scripting.Dictionary")
    Set pDictJob = CreateObject("Scripting.Dictionary")
    Set pDictExec = CreateObject("Scripting.Dictionary")
    pUser = Environ("NTJ_USER")
    pUsg = Environ("NTJ_USERG")
    pErrExit = False
    pLog = ""
End Sub

'==============================================================================
' Proprieta' di lettura
'==============================================================================
Public Property Get sJobIni() As String: sJobIni = pJobIni: End Property
Public Property Get sJobEnd() As String: sJobEnd = pJobEnd: End Property
Public Property Get sName() As String: sName = pName: End Property
Public Property Get sCommand() As String: sCommand = pCommand: End Property
Public Property Get sUser() As String: sUser = pUser: End Property
Public Property Get asUsg() As String: asUsg = pUsg: End Property
Public Property Get DictJobs() As Object: Set DictJobs = pDictJobs: End Property
Public Property Get DictJob() As Object: Set DictJob = pDictJob: End Property

'==============================================================================
' Helper
'==============================================================================
Public Function NormalizePath(ByVal sPath As String) As String
    NormalizePath = Replace(sPath, "/", "\")
End Function

Private Function ErrorProc(ByVal sResult As String, ByVal sProc As String) As String
    If sResult <> "" Then ErrorProc = sProc & ": Errore " & sResult Else ErrorProc = ""
End Function

Public Function Timestamp(Optional ByVal sPostfix As String = "") As String
    On Error GoTo Eh
    Dim s As String: s = Format(Now, "yyyymmdd:hhnnss")
    If sPostfix <> "" Then s = s & ":" & LCase(sPostfix)
    Timestamp = s
    Exit Function
Eh:
    Timestamp = ""
End Function

Public Function TimestampValidate(ByVal sTs As String) As Boolean
    On Error GoTo No
    If Len(sTs) < 15 Then GoTo No
    Dim p() As String: p = Split(sTs, ":")
    If UBound(p) < 1 Then GoTo No
    If Len(p(0)) <> 8 Or Len(p(1)) <> 6 Then GoTo No
    Dim dt As Date
    dt = DateSerial(CInt(Left(p(0), 4)), CInt(Mid(p(0), 5, 2)), CInt(Mid(p(0), 7, 2))) + _
         TimeSerial(CInt(Left(p(1), 2)), CInt(Mid(p(1), 3, 2)), CInt(Mid(p(1), 6, 2)))
    TimestampValidate = True
    Exit Function
No:
    TimestampValidate = False
End Function

Private Function IsAlphaNum(ByVal ch As String) As Boolean
    Dim c As String: c = UCase(Left(ch, 1))
    IsAlphaNum = (c >= "A" And c <= "Z") Or (c >= "0" And c <= "9") Or c = "_"
End Function

Private Function SysVar(ByVal sVar As String) As String
    Select Case sVar
        Case "OS": SysVar = IIf(InStr(1, Environ("OS"), "Windows", vbTextCompare) > 0, "WINDOWS", UCase(Environ("OS")))
        Case "OS2": SysVar = "ACCESS" & Application.Version
        Case "USER": SysVar = Environ("USERNAME")
        Case "COMPUTER": SysVar = Environ("COMPUTERNAME")
        Case "CD": SysVar = CurrentProject.Path
        Case "TEMP": SysVar = Environ("TEMP")
        Case "YYYYMMDD": SysVar = Format(Date, "yyyymmdd")
        Case "NOW": SysVar = Timestamp()
        Case Else: SysVar = "NOTFOUND"
    End Select
End Function

'--- Expand: stesse 3 fasi della versione Python ---
Public Function Expand(ByVal sText As String, ByVal dictConfig As Object) As String
    On Error GoTo Eh
    sText = Replace(sText, "%##", "#")
    sText = Replace(sText, "%#", """")
    sText = Replace(sText, "%%", "%")
    sText = Replace(sText, "%n", vbLf)
    sText = Replace(sText, "%$", "$")
    Dim out As String: out = ""
    Dim i As Long: i = 1
    Dim n As Long: n = Len(sText)
    Do While i <= n
        Dim ch As String: ch = Mid(sText, i, 1)
        If ch = "$" Then
            Dim rest As String: rest = Mid(sText, i + 1)
            If Left(rest, 1) = "{" Then
                Dim body As String: body = Mid(rest, 2)
                If Left(body, 4) = "SYS." Or Left(body, 4) = "ENV." Then
                    Dim pre As String: pre = Left(body, 4)
                    Dim j As Long: j = 5
                    Dim nm As String: nm = ""
                    Do While j <= Len(body) And IsAlphaNum(Mid(body, j, 1))
                        nm = nm & Mid(body, j, 1): j = j + 1
                    Loop
                    If nm <> "" And j <= Len(body) And Mid(body, j, 1) = "}" Then
                        If pre = "ENV." Then
                            out = out & Environ(nm)
                        Else
                            out = out & SysVar(nm)
                        End If
                        i = i + 7 + Len(nm)
                    Else
                        out = out & ch: i = i + 1
                    End If
                Else
                    Dim k As Long: k = 1
                    Dim nm2 As String: nm2 = ""
                    Do While k <= Len(body) And IsAlphaNum(Mid(body, k, 1))
                        nm2 = nm2 & Mid(body, k, 1): k = k + 1
                    Loop
                    If nm2 <> "" And k <= Len(body) And Mid(body, k, 1) = "}" Then
                        If Not dictConfig Is Nothing And dictConfig.Exists(nm2) Then
                            out = out & CStr(dictConfig(nm2))
                        Else
                            out = out & "${" & nm2 & "}"
                        End If
                        i = i + 3 + Len(nm2)
                    Else
                        out = out & ch: i = i + 1
                    End If
                End If
            Else
                out = out & ch: i = i + 1
            End If
        Else
            out = out & ch: i = i + 1
        End If
    Loop
    Expand = out
    Exit Function
Eh:
    Expand = ErrorProc(Err.Description, "Expand")
End Function

Public Function ExpandDict(ByVal dictExpand As Object, ByVal dictParam As Object) As Object
    Dim d As Object: Set d = CreateObject("Scripting.Dictionary")
    Dim k As Variant
    For Each k In dictExpand.Keys
        d.Add k, Expand(CStr(dictExpand(k)), dictParam)
    Next k
    Set ExpandDict = d
End Function

Public Function StringBool(ByVal sText As String) As Boolean
    StringBool = (LCase(Trim(sText)) = "true")
End Function

Private Function DictClone(ByVal d As Object) As Object
    Dim c As Object: Set c = CreateObject("Scripting.Dictionary")
    Dim k As Variant
    For Each k In d.Keys: c.Add k, d(k): Next k
    Set DictClone = c
End Function

'--- INI: lettura (restituisce "" se ok, il dict in ByRef) ---
Public Function ReadIniToDict(ByVal sPath As String, ByRef outDict As Object) As String
    On Error GoTo Eh
    Set outDict = CreateObject("Scripting.Dictionary")
    Dim fh As Integer: fh = FreeFile
    Open sPath For Input Access Read As #fh
    Dim sSect As String: sSect = ""
    Dim nSect As Long: nSect = 0
    Do Until EOF(fh)
        Dim ln As String: Line Input #fh, ln
        ln = Trim(ln)
        If ln <> "" And Left(ln, 1) <> ";" Then
            If Left(ln, 1) = "[" And Right(ln, 1) = "]" And Len(ln) > 2 Then
                sSect = Mid(ln, 2, Len(ln) - 2)
                If Not outDict.Exists(sSect) Then
                    outDict.Add sSect, CreateObject("Scripting.Dictionary")
                    nSect = nSect + 1
                End If
            ElseIf sSect <> "" Then
                Dim eq As Long: eq = InStr(1, ln, "=")
                If eq > 0 Then
                    Dim kk As String: kk = Trim(Left(ln, eq - 1))
                    Dim vv As String: vv = Trim(Mid(ln, eq + 1))
                    Dim dd As Object: Set dd = outDict(sSect)
                    If dd.Exists(kk) Then dd(kk) = vv Else dd.Add kk, vv
                End If
            End If
        End If
    Loop
    Close #fh
    Debug.Print "Letto file .ini " & sPath & ", Numero Sezioni: " & nSect
    ReadIniToDict = ""
    Exit Function
Eh:
    On Error Resume Next: Close #fh
    ReadIniToDict = ErrorProc(Err.Description, "ReadIniToDict")
End Function

Public Function SaveDictToIni(ByVal dataDict As Object, ByVal sPath As String) As String
    On Error GoTo Eh
    Dim fh As Integer: fh = FreeFile
    Open sPath For Output Access Write As #fh
    Dim s As Variant, kk As Variant
    For Each s In dataDict.Keys
        Print #fh, "[" & CStr(s) & "]"
        Dim dd As Object: Set dd = dataDict(s)
        For Each kk In dd.Keys
            Print #fh, CStr(kk) & "=" & CStr(dd(kk))
        Next kk
    Next s
    Close #fh
    SaveDictToIni = ""
    Exit Function
Eh:
    On Error Resume Next: Close #fh
    SaveDictToIni = ErrorProc(Err.Description, "SaveDictToIni")
End Function

'==============================================================================
' Log interno
'==============================================================================
Private Function LogStart(ByVal sLogfile As String) As String
    On Error GoTo Eh
    Dim sFolder As String: sFolder = CurrentProject.Path
    If sLogfile = "" Then sLogfile = "acJobsApp"
    If LCase(Right(sLogfile, 4)) = ".log" Then sLogfile = Left(sLogfile, Len(sLogfile) - 4)
    pLog = sFolder & "\" & sLogfile & ".log"
    LogStart = ""
    Exit Function
Eh:
    LogStart = ErrorProc(Err.Description, "LogStart")
End Function

Public Sub Log(ByVal sType As String, Optional ByVal sValue As String = "")
    Dim sLine As String: sLine = Timestamp(sType) & ": " & sValue
    Debug.Print sLine
    If pLog = "" Then Exit Sub
    On Error Resume Next
    Dim fh As Integer: fh = FreeFile
    Open pLog For Append Access Write As #fh
    Print #fh, sLine
    Close #fh
End Sub

Public Sub Log0(ByVal sResult As String, Optional ByVal sValue As String = "")
    If sResult <> "" Then Log "ERR", sResult & ": " & sValue Else Log "INFO", sValue
End Sub

Public Sub Log1(Optional ByVal sValue As String = "")
    Log "INFO", sValue
End Sub

'==============================================================================
' Metodi principali
'==============================================================================
Public Function Config(ByVal sKey As String) As String
    On Error GoTo Eh
    Dim cfg As Object: Set cfg = pDictJobs("CONFIG")
    If cfg.Exists(sKey) Then Config = CStr(cfg(sKey)) Else Config = ""
    Exit Function
Eh:
    Config = ""
End Function

Public Sub AddTimestamp(ByVal dictTemp As Object)
    dictTemp("TS.START") = pTsStart
    dictTemp("TS.END") = Timestamp()
End Sub

'--- Start: legge e valida il file .ini ---
Public Function Start(ByVal sIniParam As String) As String
    Dim sProc As String: sProc = "Start"
    Dim sResult As String: sResult = ""
    pTsStart = Timestamp()
    pJobIni = ""
    pJobEnd = ""
    Set pDictJobs = CreateObject("Scripting.Dictionary")
    Set pDictJob = CreateObject("Scripting.Dictionary")
    pCommand = ""

    If Trim(sIniParam) = "" Then
        sResult = "NTJOBSAPP: Eseguire con parametro file .ini"
        Debug.Print sResult
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If
    pJobIni = NormalizePath(sIniParam)
    If Dir(pJobIni) = "" Then
        sResult = "File .ini non esistente " & pJobIni
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If

    Dim dot As Long: dot = InStrRev(pJobIni, ".")
    If dot > 0 Then pJobEnd = Left(pJobIni, dot - 1) & ".end" Else pJobEnd = pJobIni & ".end"

    Dim raw As Object
    sResult = ReadIniToDict(pJobIni, raw)
    If sResult <> "" Then
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If
    ' Maiuscole su sezioni e chiavi
    Dim s As Variant, kk As Variant
    For Each s In raw.Keys
        Dim up As Object: Set up = CreateObject("Scripting.Dictionary")
        Dim dd As Object: Set dd = raw(s)
        For Each kk In dd.Keys
            up.Add UCase(CStr(kk)), CStr(dd(kk))
        Next kk
        pDictJobs.Add UCase(CStr(s)), up
    Next s
    Debug.Print "Letto " & pJobIni

    ' Merge NTJ.INCLUDE.XX da CONFIG (accoda sezioni prima di controlli/espansioni)
    sResult = MergeIncludes()
    If sResult <> "" Then
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If

    ' Risoluzione NTJ.VAR.READ (iniezione variabili in CONFIG prima dell'espansione)
    sResult = ResolveVarRead()
    If sResult <> "" Then
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If

    ' Chiavi riservate
    For Each s In pDictJobs.Keys
        Dim d2 As Object: Set d2 = pDictJobs(s)
        For Each kk In d2.Keys
            If kk = "TS.START" Or kk = "TS.END" Or kk = "RETURN.TYPE" Or kk = "RETURN.VALUE" _
               Or Left(kk, Len("RETURN.FILE.")) = "RETURN.FILE." Then
                sResult = ErrorProc("Usate chiavi riservate " & kk, sProc)
                Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
                Start = sResult: Exit Function
            End If
        Next kk
    Next s
    Debug.Print "Processato " & pJobIni & ", Sezioni " & Join(pDictJobs.Keys, ", ")

    If Not pDictJobs.Exists("CONFIG") Then
        sResult = ErrorProc("Sezione CONFIG non trovata in file " & pJobIni, sProc)
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If

    ' Validazione strutturale NTJ.* (FOR/NEXT, CASE, GOTO statici)
    sResult = ValidateNtj()
    If sResult <> "" Then
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If

    ' Espansione CONFIG in 2 cicli
    Dim cfg As Object: Set cfg = pDictJobs("CONFIG")
    Dim pass As Integer
    For pass = 1 To 2
        Dim tmp As Object: Set tmp = DictClone(cfg)
        For Each kk In tmp.Keys
            cfg(kk) = Expand(CStr(tmp(kk)), tmp)
        Next kk
    Next pass

    ' Espansione altre sezioni
    For Each s In pDictJobs.Keys
        If s <> "CONFIG" Then
            Debug.Print "Sezione: " & s
            Set pDictJobs(s) = ExpandDict(pDictJobs(s), cfg)
        End If
    Next s

    ' Verifica FILE.* (basename nella cartella corrente, salta FILE.OUT.*)
    Dim sb As String: sb = ""
    For Each s In pDictJobs.Keys
        If s <> "CONFIG" Then
            Dim dj As Object: Set dj = pDictJobs(s)
            For Each kk In dj.Keys
                If Left(kk, 5) = "FILE." And Left(kk, 9) <> "FILE.OUT." Then
                    Dim v As String: v = Trim(CStr(dj(kk)))
                    Dim bn As String: bn = Mid(v, InStrRev(v, "\") + 1)
                    bn = Mid(bn, InStrRev(bn, "/") + 1)
                    If Dir(CurrentProject.Path & "\" & bn) = "" And Dir(bn) = "" Then
                        sb = sb & "File richiesto non presente " & bn & vbLf
                    End If
                End If
            Next kk
        End If
    Next s
    If sb <> "" Then
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sb
        Start = sb: Exit Function
    End If

    pLogFile = Config("LOG")
    pType = Config("TYPE")
    pName = Config("NAME")
    pErrExit = StringBool(Config("EXIT"))
    sResult = LogStart(pLogFile)
    If sResult <> "" Then
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If
    If cfg.Exists("PASSWORD") Then cfg.Remove "PASSWORD"
    If pName = "" Then
        sResult = ErrorProc("NAME APP non precisato", sProc)
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If
    If Left(pType, Len("NTJOBS.APP.")) <> "NTJOBS.APP." Then
        sResult = ErrorProc("Type INI non NTJOBSAPP", sProc)
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Start = sResult: Exit Function
    End If
    Log0 "", ""
    Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
    Start = sResult
End Function

'--- MakeIni: crea ntjobsapp.ini da comando + coppie chiave/valore ---
Public Function MakeIni(ByVal sCommand As String, ParamArray kv() As Variant) As String
    Dim sProc As String: sProc = "MakeIni"
    pJobIni = ""
    If (UBound(kv) - LBound(kv) + 1) Mod 2 <> 0 Then
        Dim e1 As String: e1 = ErrorProc("Errore numero parametri comando chiave=valore ecc.", sProc)
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & e1
        MakeIni = e1: Exit Function
    End If
    Dim data As Object: Set data = CreateObject("Scripting.Dictionary")
    Dim c0 As Object: Set c0 = CreateObject("Scripting.Dictionary")
    c0.Add "TYPE", "NTJOBS.APP.1"
    data.Add "CONFIG", c0
    Dim j As Object: Set j = CreateObject("Scripting.Dictionary")
    j.Add "COMMAND", sCommand
    Dim i As Long
    For i = LBound(kv) To UBound(kv) Step 2
        Dim k As String: k = UCase(Trim(Replace(CStr(kv(i)), """", "")))
        Dim v As String: v = Trim(Replace(CStr(kv(i + 1)), """", ""))
        If j.Exists(k) Then j(k) = v Else j.Add k, v
    Next i
    data.Add "JOB_01", j
    Dim sFileTemp As String: sFileTemp = CurrentProject.Path & "\ntjobsapp.ini"
    Dim sResult As String: sResult = SaveDictToIni(data, sFileTemp)
    Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
    If sResult <> "" Then MakeIni = sResult: Exit Function
    pJobIni = sFileTemp
    MakeIni = ""
End Function

'--- Helper NTJ.* ---
Private Function GetS(ByVal d As Object, ByVal sKey As String) As String
    On Error GoTo No
    If d.Exists(sKey) Then GetS = CStr(d(sKey)) Else GetS = ""
    Exit Function
No:
    GetS = ""
End Function

'--- MergeIncludes: accoda sezioni dei file NTJ.INCLUDE.XX (Start, prima dei controlli) ---
Private Function MergeIncludes() As String
    Dim sProc As String: sProc = "_MergeIncludes"
    On Error GoTo Eh
    Dim cfg As Object: Set cfg = pDictJobs("CONFIG")
    Dim inc() As String, n As Long, k As Variant
    n = 0
    For Each k In cfg.Keys
        If Left(CStr(k), 12) = "NTJ.INCLUDE." Then
            If n = 0 Then ReDim inc(0 To 0) Else ReDim Preserve inc(0 To n)
            inc(n) = CStr(k): n = n + 1
        End If
    Next k
    If n = 0 Then MergeIncludes = "": Exit Function
    Dim i As Long, j As Long, t As String
    For i = 0 To n - 2
        For j = i + 1 To n - 1
            If inc(j) < inc(i) Then t = inc(i): inc(i) = inc(j): inc(j) = t
        Next j
    Next i
    Dim sBase As String: sBase = Left(pJobIni, InStrRev(pJobIni, "\") - 1)
    If sBase = "" Then sBase = CurrentProject.Path
    For i = 0 To n - 1
        Dim sFile As String: sFile = Trim(CStr(cfg(inc(i))))
        If sFile = "" Then MergeIncludes = ErrorProc("NTJ.INCLUDE senza file " & inc(i), sProc): Exit Function
        If LCase(Right(sFile, 4)) <> ".ini" Then MergeIncludes = ErrorProc("NTJ.INCLUDE non .ini " & sFile, sProc): Exit Function
        Dim sN As String: sN = NormalizePath(sFile)
        Dim sPath As String
        If Mid(sN, 2, 1) = ":" Or Left(sN, 2) = "\\" Then sPath = sN Else sPath = sBase & "\" & sN
        If Dir(sPath) = "" Then MergeIncludes = ErrorProc("NTJ.INCLUDE file non esistente " & sPath, sProc): Exit Function
        Dim dInc As Object
        Dim rErr As String: rErr = ReadIniToDict(sPath, dInc)
        If rErr <> "" Then MergeIncludes = ErrorProc(rErr, sProc): Exit Function
        Dim dUp As Object: Set dUp = CreateObject("Scripting.Dictionary")
        Dim sq As Variant, kq As Variant
        For Each sq In dInc.Keys
            Dim uq As Object: Set uq = CreateObject("Scripting.Dictionary")
            For Each kq In dInc(sq).Keys
                uq.Add UCase(CStr(kq)), CStr(dInc(sq)(kq))
            Next kq
            dUp.Add UCase(CStr(sq)), uq
        Next sq
        If dUp.Exists("CONFIG") Then
            For Each kq In dUp("CONFIG").Keys
                If Left(CStr(kq), 12) <> "NTJ.INCLUDE." Then
                    If cfg.Exists(kq) Then MergeIncludes = ErrorProc("NTJ.INCLUDE ridefinisce CONFIG " & kq & " da " & sPath, sProc): Exit Function
                    cfg.Add kq, CStr(dUp("CONFIG")(kq))
                End If
            Next kq
        End If
        For Each sq In dUp.Keys
            If sq <> "CONFIG" Then
                If pDictJobs.Exists(sq) Then MergeIncludes = ErrorProc("NTJ.INCLUDE sezione duplicata " & sq & " da " & sPath, sProc): Exit Function
                pDictJobs.Add sq, dUp(sq)
            End If
        Next sq
        Debug.Print "Incluso " & sPath
    Next i
    MergeIncludes = ""
    Exit Function
Eh:
    MergeIncludes = ErrorProc(Err.Description, sProc)
End Function

'--- ResolveVarRead: inietta in CONFIG le variabili NTJ.VAR.READ (Start, prima dell'espansione) ---
Private Function ResolveVarRead() As String
    Dim sProc As String: sProc = "_ResolveVarRead"
    On Error GoTo Eh
    Dim sBase As String: sBase = Left(pJobIni, InStrRev(pJobIni, "\") - 1)
    If sBase = "" Then sBase = CurrentProject.Path
    Dim arr As Variant: arr = pDictJobs.Keys
    Dim s As Variant
    For Each s In arr
        If s <> "CONFIG" Then
            Dim dd As Object: Set dd = pDictJobs(s)
            If dd.Exists("COMMAND") And UCase(CStr(dd("COMMAND"))) = "NTJ.VAR.READ" Then
                Dim sVar As String: sVar = UCase(Trim(GetS(dd, "NTJ.VAR")))
                Dim sFile As String: sFile = Trim(GetS(dd, "NTJ.VAR.READ"))
                If sVar = "" Then ResolveVarRead = ErrorProc("NTJ.VAR mancante in " & s, sProc): Exit Function
                If sFile = "" Then ResolveVarRead = ErrorProc("NTJ.VAR.READ senza file in " & s, sProc): Exit Function
                If LCase(Right(sFile, 4)) <> ".ini" Then ResolveVarRead = ErrorProc("NTJ.VAR.READ non .ini " & sFile & " in " & s, sProc): Exit Function
                Dim sN As String: sN = NormalizePath(sFile)
                Dim sPath As String
                If Mid(sN, 2, 1) = ":" Or Left(sN, 2) = "\\" Then sPath = sN Else sPath = sBase & "\" & sN
                If Dir(sPath) = "" Then ResolveVarRead = ErrorProc("NTJ.VAR.READ file non esistente " & sPath & " in " & s, sProc): Exit Function
                Dim dInc As Object
                Dim rErr As String: rErr = ReadIniToDict(sPath, dInc)
                If rErr <> "" Then ResolveVarRead = ErrorProc(rErr, sProc): Exit Function
                Dim found As Boolean: found = False
                Dim fs As Variant, fk As Variant
                For Each fs In dInc.Keys
                    If UCase(CStr(fs)) = "CONFIG" Then
                        For Each fk In dInc(fs).Keys
                            If UCase(CStr(fk)) = sVar Then
                                Dim cc As Object: Set cc = pDictJobs("CONFIG")
                                If cc.Exists(sVar) Then cc(sVar) = CStr(dInc(fs)(fk)) Else cc.Add sVar, CStr(dInc(fs)(fk))
                                found = True
                                Exit For
                            End If
                        Next fk
                    End If
                    If found Then Exit For
                Next fs
                If Not found Then ResolveVarRead = ErrorProc("NTJ.VAR.READ chiave " & sVar & " non trovata in " & sPath, sProc): Exit Function
                Debug.Print "Letta variabile " & sVar & " da " & sPath
            End If
        End If
    Next s
    ResolveVarRead = ""
    Exit Function
Eh:
    ResolveVarRead = ErrorProc(Err.Description, sProc)
End Function

'--- CheckNtjTarget: valida destinazione statica (messaggio puro o ""). Salta se "$". ---
Private Function CheckNtjTarget(ByVal sTarget As String) As String
    Dim t As String: t = Trim(sTarget)
    If t = "" Then CheckNtjTarget = "NTJ.TARGET mancante o vuoto": Exit Function
    If InStr(1, t, "$") > 0 Then CheckNtjTarget = "": Exit Function
    If UCase(t) = "CONFIG" Or Not pDictJobs.Exists(UCase(t)) Then
        CheckNtjTarget = "NTJ.TARGET non trovato: " & t
    Else
        CheckNtjTarget = ""
    End If
End Function

'--- ValidateNtj: validazione strutturale comandi interni (Start). Ritorna errore o "". ---
Private Function ValidateNtj() As String
    Dim sProc As String: sProc = "_ValidateNtj"
    On Error GoTo Eh
    Dim order() As String, n As Long, s As Variant
    n = 0
    For Each s In pDictJobs.Keys
        If s <> "CONFIG" Then
            If n = 0 Then ReDim order(0 To 0) Else ReDim Preserve order(0 To n)
            order(n) = CStr(s): n = n + 1
        End If
    Next s
    Dim depth As Long: depth = 0
    Dim i As Long
    For i = 0 To n - 1
        Dim dd As Object: Set dd = pDictJobs(order(i))
        Dim cmd As String: cmd = ""
        If dd.Exists("COMMAND") Then cmd = UCase(CStr(dd("COMMAND")))
        If cmd = "NTJ.FOR" Then
            If Trim(GetS(dd, "NTJ.VAR")) = "" Then ValidateNtj = ErrorProc("NTJ.VAR mancante in " & order(i), sProc): Exit Function
            If Not dd.Exists("NTJ.VAR.VALUES") Then ValidateNtj = ErrorProc("NTJ.VAR.VALUES mancante in " & order(i), sProc): Exit Function
            depth = depth + 1
        ElseIf cmd = "NTJ.NEXT" Then
            If depth = 0 Then ValidateNtj = ErrorProc("NTJ.NEXT senza FOR in " & order(i), sProc): Exit Function
            depth = depth - 1
        ElseIf cmd = "NTJ.GOTO" Then
            Dim g As String: g = CheckNtjTarget(GetS(dd, "NTJ.TARGET"))
            If g <> "" Then ValidateNtj = ErrorProc(g & " in " & order(i), sProc): Exit Function
        ElseIf cmd = "NTJ.CASE" Then
            If Not dd.Exists("NTJ.VALUE") Then ValidateNtj = ErrorProc("NTJ.VALUE mancante in " & order(i), sProc): Exit Function
            Dim k2 As Variant
            For Each k2 In dd.Keys
                If Left(CStr(k2), 10) = "NTJ.VALUE." And CStr(k2) <> "NTJ.VALUE" Then
                    If Not dd.Exists("NTJ.TARGET." & Mid(CStr(k2), 11)) Then ValidateNtj = ErrorProc("NTJ.CASE coppie incomplete in " & order(i), sProc): Exit Function
                End If
                If Left(CStr(k2), 11) = "NTJ.TARGET." And CStr(k2) <> "NTJ.TARGET.ELSE" Then
                    If Not dd.Exists("NTJ.VALUE." & Mid(CStr(k2), 12)) Then ValidateNtj = ErrorProc("NTJ.CASE coppie incomplete in " & order(i), sProc): Exit Function
                End If
            Next k2
            Dim sfx As Variant
            For Each sfx In dd.Keys
                If Left(CStr(sfx), 11) = "NTJ.TARGET." And CStr(sfx) <> "NTJ.TARGET.ELSE" Then
                    Dim gt As String: gt = CheckNtjTarget(GetS(dd, CStr(sfx)))
                    If gt <> "" Then ValidateNtj = ErrorProc(gt & " in " & order(i), sProc): Exit Function
                End If
            Next sfx
            If Trim(GetS(dd, "NTJ.TARGET.ELSE")) <> "" Then
                Dim ge As String: ge = CheckNtjTarget(GetS(dd, "NTJ.TARGET.ELSE"))
                If ge <> "" Then ValidateNtj = ErrorProc(ge & " in " & order(i), sProc): Exit Function
            End If
        ElseIf cmd = "NTJ.EXIT" Or cmd = "NTJ.VAR.READ" Then
        ElseIf Left(cmd, 4) = "NTJ." Then
            ValidateNtj = ErrorProc("Comando interno sconosciuto " & cmd & " in " & order(i), sProc): Exit Function
        End If
    Next i
    If depth <> 0 Then ValidateNtj = ErrorProc("NTJ.FOR senza NTJ.NEXT", sProc): Exit Function
    ValidateNtj = ""
    Exit Function
Eh:
    ValidateNtj = ErrorProc(Err.Description, sProc)
End Function

'--- RecordNtj: registra l'esito di un comando interno nella sua sezione ---
Private Sub RecordNtj(ByVal sKey As String, ByVal sType As String, ByVal sValue As String)
    If pDictJob.Exists("RETURN.TYPE") Then pDictJob("RETURN.TYPE") = sType Else pDictJob.Add "RETURN.TYPE", sType
    If pDictJob.Exists("RETURN.VALUE") Then pDictJob("RETURN.VALUE") = sValue Else pDictJob.Add "RETURN.VALUE", sValue
    AddTimestamp pDictJob
    Set pDictJobs(sKey) = DictClone(pDictJob)
End Sub

'--- RebuildLoopVars: ricostruisce le variabili di ciclo attive dallo stack ---
Private Function RebuildLoopVars(ByVal st As Collection) As Object
    Dim d As Object: Set d = CreateObject("Scripting.Dictionary")
    Dim fr As Variant
    For Each fr In st
        Dim vals As Variant: vals = fr("VALUES")
        d(fr("VAR")) = vals(fr("IDX"))
    Next fr
    Set RebuildLoopVars = d
End Function

'--- JobReturn: registra l'esito del job corrente (dentro la callback di Run) ---
Public Function JobReturn(ByVal sResult As String, Optional ByVal sValue As String = "", Optional ByVal dictFiles As Object = Nothing) As String
    Dim sProc As String: sProc = "Return"
    Dim sRT As String: sRT = IIf(sResult <> "", "E", "S")
    If sValue = "" And sRT = "E" Then sValue = sResult
    If Not dictFiles Is Nothing Then
        Dim f As Variant
        For Each f In dictFiles.Keys
            Dim fp As String: fp = NormalizePath(CStr(dictFiles(f)))
            Dim bn As String: bn = Mid(fp, InStrRev(fp, "\") + 1)
            If Dir(CurrentProject.Path & "\" & bn) = "" And Dir(bn) = "" Then
                Dim e2 As String: e2 = ErrorProc("Errore file non presente : " & CStr(dictFiles(f)), sProc)
                Debug.Print "Eseguita ntjobsapp." & sProc & ": " & e2
                JobReturn = e2: Exit Function
            End If
            dictFiles(f) = bn
        Next f
        For Each f In dictFiles.Keys
            If pDictJob.Exists("RETURN.FILE." & f) Then pDictJob("RETURN.FILE." & f) = CStr(dictFiles(f)) _
            Else pDictJob.Add "RETURN.FILE." & f, CStr(dictFiles(f))
        Next f
    End If
    If pDictJob.Exists("RETURN.TYPE") Then pDictJob("RETURN.TYPE") = sRT Else pDictJob.Add "RETURN.TYPE", sRT
    If pDictJob.Exists("RETURN.VALUE") Then pDictJob("RETURN.VALUE") = sValue Else pDictJob.Add "RETURN.VALUE", sValue
    AddTimestamp pDictJob
    Dim out As String: out = ErrorProc(sResult, sProc)
    Debug.Print "Eseguita ntjobsapp." & sProc & ": " & out
    JobReturn = out
End Function

'--- Run: esegue le sezioni con program counter (salti/cicli NTJ.*) ---
Public Function Run(ByVal sCallback As String) As String
    Dim sResult As String: sResult = ""
    Dim order() As String, n As Long, s As Variant
    n = 0
    For Each s In pDictJobs.Keys
        If s <> "CONFIG" Then
            If n = 0 Then ReDim order(0 To 0) Else ReDim Preserve order(0 To n)
            order(n) = CStr(s): n = n + 1
        End If
    Next s
    Dim idx As Object: Set idx = CreateObject("Scripting.Dictionary")
    Dim i As Long
    For i = 0 To n - 1: idx.Add order(i), i: Next i
    Dim st As Collection: Set st = New Collection
    Dim loopVars As Object: Set loopVars = CreateObject("Scripting.Dictionary")
    Dim pc As Long: pc = 0
    Dim nSteps As Long: nSteps = 0
    Dim sKey As String, sCmdU As String, lv As Variant
    Do While pc >= 0 And pc < n
        nSteps = nSteps + 1
        If nSteps > NTJ_MAX_STEPS Then
            sResult = ErrorProc("Limite iterazioni superato (possibile loop infinito)", "Run")
            Log sResult, ""
            Run = sResult: Exit Function
        End If
        sKey = order(pc)
        Debug.Print "Esecuzione Command " & sKey
        If loopVars.Count > 0 Then
            Dim ctx As Object: Set ctx = DictClone(pDictJobs("CONFIG"))
            For Each lv In loopVars.Keys: ctx(lv) = loopVars(lv): Next lv
            Set pDictJob = ExpandDict(DictClone(pDictJobs(sKey)), ctx)
        Else
            Set pDictJob = DictClone(pDictJobs(sKey))
        End If
        If pDictJob.Exists("COMMAND") Then pCommand = CStr(pDictJob("COMMAND")) Else pCommand = ""
        sCmdU = UCase(pCommand)

        If sCmdU = "NTJ.EXIT" Then
            RecordNtj sKey, "S", GetS(pDictJob, "PARAM.VALUE")
            Log1 "Eseguito comando interno: NTJ.EXIT, Sezione: " & sKey & ", TS: " & Timestamp()
            Set st = New Collection
            Set loopVars = CreateObject("Scripting.Dictionary")
            sResult = ""
            Exit Do
        ElseIf sCmdU = "NTJ.GOTO" Then
            Dim sRawTgt As String: sRawTgt = Trim(GetS(pDictJob, "NTJ.TARGET"))
            If sRawTgt = "" Or Not idx.Exists(UCase(sRawTgt)) Then
                sResult = ErrorProc("NTJ.TARGET non trovato: " & sRawTgt, "Run")
                RecordNtj sKey, "E", sResult
                Log sResult, ""
                Exit Do
            End If
            RecordNtj sKey, "S", UCase(sRawTgt)
            Log1 "Eseguito comando interno: NTJ.GOTO " & UCase(sRawTgt) & ", Sezione: " & sKey & ", TS: " & Timestamp()
            Set st = New Collection
            Set loopVars = CreateObject("Scripting.Dictionary")
            pc = idx(UCase(sRawTgt))
        ElseIf sCmdU = "NTJ.FOR" Then
            Dim sVar As String: sVar = UCase(Trim(GetS(pDictJob, "NTJ.VAR")))
            Dim parts() As String: parts = Split(GetS(pDictJob, "NTJ.VAR.VALUES"), ",")
            Dim vals() As String, nc As Long, pp As Long: nc = -1
            For pp = LBound(parts) To UBound(parts)
                If Trim(parts(pp)) <> "" Then
                    nc = nc + 1
                    If nc = 0 Then ReDim vals(0 To 0) Else ReDim Preserve vals(0 To nc)
                    vals(nc) = Trim(parts(pp))
                End If
            Next pp
            RecordNtj sKey, "S", sVar & " in " & (nc + 1) & " valori"
            Log1 "Eseguito comando interno: NTJ.FOR " & sVar & ", Sezione: " & sKey & ", TS: " & Timestamp()
            If nc < 0 Then
                Dim depth2 As Long: depth2 = 0
                Dim j2 As Long: j2 = pc + 1
                Do While j2 < n
                    Dim cj As String: cj = ""
                    If pDictJobs(order(j2)).Exists("COMMAND") Then cj = UCase(CStr(pDictJobs(order(j2))("COMMAND")))
                    If cj = "NTJ.FOR" Then
                        depth2 = depth2 + 1
                    ElseIf cj = "NTJ.NEXT" Then
                        If depth2 = 0 Then Exit Do
                        depth2 = depth2 - 1
                    End If
                    j2 = j2 + 1
                Loop
                pc = j2 + 1
            Else
                Dim fr As Object: Set fr = CreateObject("Scripting.Dictionary")
                fr.Add "VAR", sVar: fr.Add "VALUES", vals
                fr.Add "IDX", CLng(0): fr.Add "FOR_PC", pc
                st.Add fr
                Set loopVars = RebuildLoopVars(st)
                pc = pc + 1
            End If
        ElseIf sCmdU = "NTJ.NEXT" Then
            If st.Count = 0 Then
                sResult = ErrorProc("NTJ.NEXT senza FOR", "Run")
                RecordNtj sKey, "E", sResult
                Log sResult, ""
                Exit Do
            End If
            Dim frN As Object: Set frN = st(st.Count)
            frN("IDX") = CLng(frN("IDX")) + 1
            Dim vN As Variant: vN = frN("VALUES")
            RecordNtj sKey, "S", "Ciclo " & CStr(frN("VAR")) & ": " & frN("IDX") & "/" & (UBound(vN) + 1)
            Log1 "Eseguito comando interno: NTJ.NEXT, Sezione: " & sKey & ", TS: " & Timestamp()
            If CLng(frN("IDX")) <= UBound(vN) Then
                Set loopVars = RebuildLoopVars(st)
                pc = CLng(frN("FOR_PC")) + 1
            Else
                st.Remove st.Count
                Set loopVars = RebuildLoopVars(st)
                pc = pc + 1
            End If
        ElseIf sCmdU = "NTJ.CASE" Then
            Dim sDisc As String: sDisc = GetS(pDictJob, "NTJ.VALUE")
            Dim sDest As String: sDest = ""
            Dim kk2 As Variant
            For Each kk2 In pDictJob.Keys
                If Left(CStr(kk2), 10) = "NTJ.VALUE." And CStr(kk2) <> "NTJ.VALUE" Then
                    If CStr(pDictJob(kk2)) = sDisc Then
                        sDest = Trim(GetS(pDictJob, "NTJ.TARGET." & Mid(CStr(kk2), 11)))
                        Exit For
                    End If
                End If
            Next kk2
            If sDest = "" Then sDest = Trim(GetS(pDictJob, "NTJ.TARGET.ELSE"))
            If sDest <> "" Then
                If Not idx.Exists(UCase(sDest)) Then
                    sResult = ErrorProc("NTJ.TARGET non trovato: " & sDest, "Run")
                    RecordNtj sKey, "E", sResult
                    Log sResult, ""
                    Exit Do
                End If
                RecordNtj sKey, "S", "-> " & UCase(sDest)
                Log1 "Eseguito comando interno: NTJ.CASE -> " & UCase(sDest) & ", Sezione: " & sKey & ", TS: " & Timestamp()
                Set st = New Collection
                Set loopVars = CreateObject("Scripting.Dictionary")
                pc = idx(UCase(sDest))
            Else
                RecordNtj sKey, "S", "(next)"
                Log1 "Eseguito comando interno: NTJ.CASE (next), Sezione: " & sKey & ", TS: " & Timestamp()
                pc = pc + 1
            End If
        ElseIf sCmdU = "NTJ.VAR.READ" Then
            RecordNtj sKey, "S", GetS(pDictJob, "NTJ.VAR.READ")
            Log1 "Eseguito comando interno: NTJ.VAR.READ, Sezione: " & sKey & ", TS: " & Timestamp()
            pc = pc + 1
        ElseIf Left(sCmdU, 4) = "NTJ." Then
            sResult = ErrorProc("Comando interno sconosciuto: " & pCommand, "Run")
            RecordNtj sKey, "E", sResult
            Log sResult, ""
            Exit Do
        ElseIf pCommand = "" Then
            sResult = "COMMAND non trovato in " & sKey
            Log sResult, ""
            pc = pc + 1
        Else
            Log1 "Eseguo il comando: " & pCommand & ", Sezione: " & sKey & ", TS: " & Timestamp() & ", Risultato: " & sResult
            sResult = CStr(Application.Run(sCallback, pDictJob))
            Dim stored As Object: Set stored = pDictJobs(sKey)
            Dim nk As Variant
            For Each nk In pDictJob.Keys
                If Not stored.Exists(nk) Then stored.Add nk, pDictJob(nk)
            Next nk
            Log1 "Eseguito il comando: " & pCommand & ", Sezione: " & sKey & ", TS: " & Timestamp() & ", Risultato: " & sResult
            If sResult <> "" And pErrExit Then Exit Do
            pc = pc + 1
        End If
    Loop
    Run = sResult
End Function

'--- End: scrive il file .end, ritorna exit code 0/1/2 ---
Public Function End(ByVal sResult As String) As Long
    Dim sProc As String: sProc = "End"
    Dim bFatal As Boolean: bFatal = False
    Dim nResult As Long: nResult = 0
    If pDictJobs.Count = 0 Then
        nResult = 1
        Set pDictJobs = CreateObject("Scripting.Dictionary")
        pDictJobs.Add "CONFIG", CreateObject("Scripting.Dictionary")
        bFatal = True
    End If
    If sResult <> "" Then nResult = 2: bFatal = True
    Dim t As Object: Set t = CreateObject("Scripting.Dictionary")
    t.Add "RETURN.TYPE", ""
    t.Add "RETURN.VALUE", ""
    If bFatal Then t("RETURN.TYPE") = "E": t("RETURN.VALUE") = sResult
    AddTimestamp t
    Dim cfg As Object: Set cfg = pDictJobs("CONFIG")
    Dim k As Variant
    For Each k In t.Keys
        If cfg.Exists(k) Then cfg(k) = t(k) Else cfg.Add k, t(k)
    Next k
    Dim w As String: w = SaveDictToIni(pDictJobs, pJobEnd)
    If w = "" Then Debug.Print "Creato file " & pJobEnd
    Log sResult, "Fine applicazione " & pName
    Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
    End = nResult
End Function

'--- Exec: lancia una ntjobsapp esterna in background ---
' sScript: .py (via python) o .jar (via java -jar) o eseguibile diretto.
' dictJobs: chiave=sezione, valore=Dictionary job oppure Collection/Array di Dictionary (-> SEZ_01, _02...).
Public Function Exec(ByVal sScript As String, Optional ByVal dictConfig As Object = Nothing, Optional ByVal dictJobs As Object = Nothing, Optional ByVal sID As String = "") As String
    Dim sProc As String: sProc = "Exec"
    Dim sResult As String: sResult = ""
    On Error GoTo Eh
    Dim okID As Boolean: okID = (Len(sID) > 0)
    Dim i As Long
    For i = 1 To Len(sID)
        Dim ch As String: ch = Mid(sID, i, 1)
        If Not (ch Like "[A-Za-z0-9]" Or ch = "_" Or ch = "-") Then okID = False: Exit For
    Next i
    If Not okID Then
        sResult = ErrorProc("sID non valido " & sID, sProc)
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Exec = sResult: Exit Function
    End If
    If Trim(sScript) = "" Then
        sResult = ErrorProc("Script da eseguire non precisato", sProc)
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Exec = sResult: Exit Function
    End If
    Dim sNorm As String: sNorm = NormalizePath(sScript)
    If Dir(sNorm) = "" Then
        sResult = ErrorProc("Script non esistente " & sNorm, sProc)
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Exec = sResult: Exit Function
    End If
    Dim sFolder As String: sFolder = Left(sNorm, InStrRev(sNorm, "\") - 1)
    If sFolder = "" Then sFolder = CurrentProject.Path
    Dim sIni As String: sIni = sFolder & "\ntjobsapp_" & sID & ".ini"
    Dim sEndF As String: sEndF = sFolder & "\ntjobsapp_" & sID & ".end"

    Dim data As Object: Set data = CreateObject("Scripting.Dictionary")
    Dim cfg As Object: Set cfg = CreateObject("Scripting.Dictionary")
    cfg.Add "TYPE", "NTJOBS.APP.1"
    If Not dictConfig Is Nothing Then
        Dim kc As Variant
        For Each kc In dictConfig.Keys
            Dim uk As String: uk = UCase(CStr(kc))
            If cfg.Exists(uk) Then cfg(uk) = CStr(dictConfig(kc)) Else cfg.Add uk, CStr(dictConfig(kc))
        Next kc
    End If
    data.Add "CONFIG", cfg
    If Not dictJobs Is Nothing Then
        Dim s As Variant
        For Each s In dictJobs.Keys
            Dim sSec As String: sSec = UCase(CStr(s))
            If TypeName(dictJobs(s)) = "Dictionary" Then
                data.Add sSec, UpperDict(dictJobs(s))
            Else
                Dim idx As Integer: idx = 1
                Dim it As Variant
                For Each it In dictJobs(s)
                    data.Add sSec & "_" & Format(idx, "00"), UpperDict(it)
                    idx = idx + 1
                Next it
            End If
        Next s
    End If
    sResult = SaveDictToIni(data, sIni)
    If sResult <> "" Then
        sResult = ErrorProc(sResult, sProc)
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & sResult
        Exec = sResult: Exit Function
    End If
    On Error Resume Next: Kill sEndF: On Error GoTo Eh
    Dim cmd As String
    If LCase(Right(sNorm, 3)) = ".py" Then
        cmd = "python """ & sNorm & """ """ & sIni & """"
    ElseIf LCase(Right(sNorm, 4)) = ".jar" Then
        cmd = "java -jar """ & sNorm & """ """ & sIni & """"
    Else
        cmd = """" & sNorm & """ """ & sIni & """"
    End If
    On Error GoTo Eh
    Shell cmd, vbHide
    Dim info As Object: Set info = CreateObject("Scripting.Dictionary")
    info.Add "INI", sIni: info.Add "END", sEndF: info.Add "SCRIPT", sNorm: info.Add "TS", Timestamp()
    If pDictExec.Exists(sID) Then pDictExec.Remove sID
    pDictExec.Add sID, info
    Log1 "Eseguita ntjobsapp esterna: " & sNorm & ", ID: " & sID & ", File: " & sIni
    Debug.Print "Eseguita ntjobsapp." & sProc & ": "
    Exec = ""
    Exit Function
Eh:
    Exec = ErrorProc(Err.Description, sProc)
End Function

Private Function UpperDict(ByVal d As Object) As Object
    Dim u As Object: Set u = CreateObject("Scripting.Dictionary")
    Dim k As Variant
    For Each k In d.Keys
        u.Add UCase(CStr(k)), CStr(d(k))
    Next k
    Set UpperDict = u
End Function

'--- ExecReturn: attende ntjobsapp_[sID].end. Vuoto (0 chiavi) = non finito. ---
Public Function ExecReturn(ByVal sID As String, Optional ByVal nTimeout As Long = 30) As Object
    Dim sProc As String: sProc = "ExecReturn"
    Dim out As Object: Set out = CreateObject("Scripting.Dictionary")
    On Error GoTo Eh
    If Len(sID) = 0 Then
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & ErrorProc("sID non valido " & sID, sProc)
        out.Add "ERROR", "sID non valido " & sID
        Set ExecReturn = out: Exit Function
    End If
    Dim sEndF As String, sIni As String
    If pDictExec.Exists(sID) Then
        sEndF = CStr(pDictExec(sID)("END")): sIni = CStr(pDictExec(sID)("INI"))
    Else
        sEndF = CurrentProject.Path & "\ntjobsapp_" & sID & ".end"
        sIni = CurrentProject.Path & "\ntjobsapp_" & sID & ".ini"
    End If
    Dim t0 As Single: t0 = Timer
    Do While Dir(sEndF) = ""
        If Timer - t0 >= nTimeout Then
            Debug.Print "Eseguita ntjobsapp." & sProc & ": "
            Set ExecReturn = out: Exit Function ' vuoto = non finito
        End If
        Sleep 500: DoEvents
    Loop
    Sleep 200
    Dim rd As Object
    Dim rErr As String: rErr = ReadIniToDict(sEndF, rd)
    If rErr <> "" Then
        Debug.Print "Eseguita ntjobsapp." & sProc & ": " & ErrorProc(rErr, sProc)
        out.Add "ERROR", rErr
        Set ExecReturn = out: Exit Function
    End If
    On Error Resume Next: Kill sEndF: Kill sIni: On Error GoTo Eh
    If pDictExec.Exists(sID) Then pDictExec.Remove sID
    Log1 "Letto risultato ntjobsapp esterna ID: " & sID & ", Sezioni: " & rd.Count
    Debug.Print "Eseguita ntjobsapp." & sProc & ": "
    Set ExecReturn = rd
    Exit Function
Eh:
    Set out = CreateObject("Scripting.Dictionary")
    out.Add "ERROR", Err.Description
    Set ExecReturn = out
End Function
