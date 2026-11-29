# ntJobsApp — README

> Framework per creare applicazioni batch eseguite da riga di comando.
> Framework for building command-line batch applications.

**English version below — scroll down.**

---

## Italiano

### Cos'è una ntJobsApp

Una **ntJobsApp** è un'applicazione batch che si lancia da **riga di comando** con un solo parametro: un file `.ini`.

```
mia_app.py lavoro.ini   →   lavoro.end (+ codice di uscita 0/1/2)
```

Il file `.ini` non è una semplice configurazione: è lo **script di un microlinguaggio**. Ogni sezione (tranne `[CONFIG]`) è un **job** con un `COMMAND=` più parametri `PARAM.*` e file `FILE.*`; la sezione `[CONFIG]` porta impostazioni globali (`TYPE`, `NAME`, `EXIT`, `LOG`), **variabili `$NOME`** riusabili nei job e comandi interni di flusso **`NTJ.*`** (`NTJ.FOR`/`NTJ.NEXT`, `NTJ.CASE`, `NTJ.GOTO`, `NTJ.EXIT`, …). Alla fine l'app restituisce un file **`.end`** (stesso nome, formato `.ini`) con l'esito di ogni job (`RETURN.TYPE`, `RETURN.VALUE`, `RETURN.FILE.*`, `TS.START/TS.END`) e un codice di uscita: `0` = tutto OK, `1` = errore prima dei job, `2` = errore in uno o più job.

A eseguire lo script c'è la classe **`acJobsApp`**, usata tramite l'istanza **`jData`**. Ogni app segue sempre lo stesso template:

1. `jData.Start()` — legge e valida lo script `.ini` (include, variabili, controlli)
2. `jData.Run(cbCommands)` — esegue ogni sezione chiamando la tua funzione `cbCommands`
3. `jData.End(sResult)` — scrive il `.end`, il log, imposta l'exit code

La tua parte è solo: scrivere lo script `.ini` + la funzione `cbCommands`, che per ogni job fa il lavoro e chiama `jData.Return(...)` per registrarne l'esito.

### Le 3 versioni del framework e i test

Il framework è fornito in **3 linguaggi** con stesso scopo e struttura: **Python** (versione principale e più testata, `acJobsApp.py`, file unico senza dipendenze), **Java** (`acJobsApp.java`) e **VBA per Access** (`acJobsApp.cls`). Basta **includere `acJobsApp`** nel progetto e usare il template sopra.

Per vedere come si usa nella pratica, guarda i **test di esempio** (usano il file condiviso `test_acJobsApp.ini`, con anche job `NTJ.*` e verifiche automatiche):
- `test_acJobsApp.py` (Python), `test_acJobsApp.java` (Java), `test_acJobsApp.bas` (VBA/Access).

### Manuale d'uso

| File | Contenuto |
|---|---|
| [acJobsApp_man_it.md](acJobsApp_man_it.md) | Manuale d'uso italiano: `.ini`/`.end`, ciclo di vita, variabili `$`, comandi `NTJ.*`, esempi |
| [acJobsApp_man_en.md](acJobsApp_man_en.md) | Same user manual in English |
| [aiSys_man_it.md](aiSys_man_it.md) | Manuale d'uso di `aiSys`: timestamp, `Expand`, file CSV/INI, stringhe, log |
| [aiSys_man_en.md](aiSys_man_en.md) | Same `aiSys` user manual in English |

`aiSys.py` è una libreria di supporto con piccole funzioni di utilità di un altro progetto; alcune sono **inglobate (copiate) anche in `acJobsApp.py`**, che resta così un file unico senza dipendenze.

### Integrazione con ntJobsOS

Le ntJobsApp si integrano con l'orchestratore **[ntJobsOS](https://github.com/ntgcorp/ntJobsOS)**: permette a **utenti conosciuti** di **eseguire da remoto** le ntJobsApp e di riceverne il ritorno via **share cloud** ed **email** (file `.end`, log ed eventuali file restituiti).

### Esempio minimo (30 secondi)

`lavoro.ini`:
```ini
[CONFIG]
TYPE=NTJOBS.APP.1.0
NAME=DEMO
EXIT=TRUE
LOG=demo.log

[JOB1]
COMMAND=HELLO
PARAM.NAME=Mario
```

`demo_app.py`:
```python
from acJobsApp import acJobsApp
jData = acJobsApp()

def cbCommands(dJob):
    if dJob.get("COMMAND") == "HELLO":
        sName = dJob.get("PARAM.NAME", "mondo")
        return jData.Return("", f"Ciao {sName}!")
    return jData.Return(f"Comando sconosciuto: {dJob.get('COMMAND')}")

if __name__ == "__main__":
    sResult = jData.Start()
    if sResult != "":
        jData.End(sResult)
    else:
        jData.End(jData.Run(cbCommands))
```

Esegui: `python demo_app.py lavoro.ini` → produce `lavoro.end` + `demo.log`, exit code `0/1/2`.

---

## English

### What is an ntJobsApp

An **ntJobsApp** is a batch application run from the **command line** with a single parameter: an `.ini` file.

```
my_app.py work.ini   →   work.end (+ exit code 0/1/2)
```

The `.ini` file is not just configuration: it is the **script of a micro-language**. Each section (except `[CONFIG]`) is a **job** with a `COMMAND=` plus `PARAM.*` parameters and `FILE.*` files; the `[CONFIG]` section holds global settings (`TYPE`, `NAME`, `EXIT`, `LOG`), reusable **`$NAME` variables** and flow-control **`NTJ.*`** commands (`NTJ.FOR`/`NTJ.NEXT`, `NTJ.CASE`, `NTJ.GOTO`, `NTJ.EXIT`, …). At the end the app returns an **`.end`** file (same name, `.ini` format) with each job's outcome (`RETURN.TYPE`, `RETURN.VALUE`, `RETURN.FILE.*`, `TS.START/TS.END`) plus an exit code: `0` = all OK, `1` = error before the jobs, `2` = error in one or more jobs.

The script is executed by the **`acJobsApp`** class through the **`jData`** instance. Every app follows the same template:

1. `jData.Start()` — reads and validates the `.ini` script (includes, variables, checks)
2. `jData.Run(cbCommands)` — runs each section by calling your `cbCommands` function
3. `jData.End(sResult)` — writes the `.end` file, the log, sets the exit code

Your part is only: writing the `.ini` script + the `cbCommands` function, which does each job's work and calls `jData.Return(...)` to record its outcome.

### The 3 framework versions and the tests

The framework ships in **3 languages** with the same purpose and structure: **Python** (main and most tested version, `acJobsApp.py`, single dependency-free file), **Java** (`acJobsApp.java`) and **VBA for Access** (`acJobsApp.cls`). Just **include `acJobsApp`** in your project and follow the template above.

To see it in practice, look at the **sample tests** (they share `test_acJobsApp.ini`, including `NTJ.*` jobs with automatic checks):
- `test_acJobsApp.py` (Python), `test_acJobsApp.java` (Java), `test_acJobsApp.bas` (VBA/Access).

### User manual

| File | Contents |
|---|---|
| [acJobsApp_man_it.md](acJobsApp_man_it.md) | Manuale d'uso italiano di `acJobsApp` |
| [acJobsApp_man_en.md](acJobsApp_man_en.md) | English user manual: `.ini`/`.end` files, lifecycle, `$` variables, `NTJ.*` commands, examples |
| [aiSys_man_it.md](aiSys_man_it.md) | Manuale d'uso italiano di `aiSys` |
| [aiSys_man_en.md](aiSys_man_en.md) | English user manual for `aiSys`: timestamps, `Expand`, CSV/INI files, strings, logging |

`aiSys.py` is a support library with small utility functions from another project; some are **embedded (copied) into `acJobsApp.py`**, which stays a single dependency-free file.

### Integration with ntJobsOS

ntJobsApps integrate with the **[ntJobsOS](https://github.com/ntgcorp/ntJobsOS)** orchestrator: it lets **known users** **run ntJobsApps remotely** and get the results back via **cloud share** and **email** (`.end` file, log and any returned files).

### Minimal example (30 seconds)

`work.ini`:
```ini
[CONFIG]
TYPE=NTJOBS.APP.1.0
NAME=DEMO
EXIT=TRUE
LOG=demo.log

[JOB1]
COMMAND=HELLO
PARAM.NAME=Mario
```

`demo_app.py`: same as the Italian example above — `Start()` → `Run(cbCommands)` → `End(sResult)`.

Run: `python demo_app.py work.ini` → produces `work.end` + `demo.log`, exit code `0/1/2`.
