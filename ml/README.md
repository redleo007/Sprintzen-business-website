# Phase 1 · Read sprint data

The [notebook](01_load_tawos.ipynb) reads the sprint dates needed for two questions. How long did a sprint last? Did it finish after its planned end? No model is trained here.

## First run on Windows

From the repo root in PowerShell, use Python 3.12. For Python 3.11, replace `-3.12` with `-3.11`.

```powershell
cd ml
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m jupyter lab 01_load_tawos.ipynb
```

Use **Run All** with `SOURCE = "sample"` first. Six invented sprints exercise the same queries as the real loader. Three rows have usable dates. This is a code check, never research evidence.

## Load the public release

1. Get the [TAWOS dump](https://doi.org/10.5522/04/21308124) and note its release. Follow the [authors' instructions](https://github.com/SOLAR-group/TAWOS#installation-instructions). This is a MySQL 8 dump. Keep it separate from the Supabase app. Extract the SQL file under the ignored `ml/data/` directory.
2. Import into an empty **local** MySQL 8 research database. For example, run `mysql -u root -p` and then the following in the MySQL prompt. Substitute the extracted file's absolute path.

```sql
CREATE DATABASE tawos CHARACTER SET utf8mb4;
USE tawos;
SOURCE C:/research/ml/data/tawos.sql
SELECT COUNT(*) FROM Sprint;
```

3. Use a local MySQL account with SELECT access to the imported schema. In the first code cell change `SOURCE` to `"tawos"`. Restart the kernel and run all cells. Enter the database name, local username and password when prompted. No Supabase keys are involved. A failed import or connection stops the run.
4. Record the version, observed counts, exclusions and date coverage before selecting a time cutoff. The [original publication](https://solar.cs.ucl.ac.uk/pdf/tawosi2022msr.pdf) describes 508,963 issues across 44 projects. [Version 1.1](https://github.com/SOLAR-group/TAWOS#contents) lists 458,232 across 39 after five projects were removed. Issue counts are different from eligible sprint counts.

**Limitations.** Jira closure is an approximation of delivery. Check whether planned dates were revised and whether sprint timestamps use a consistent time convention. Final issue assignments, completed scope and closure times can reveal the answer. Keep them out of planning-time features. TAWOS shows open-source contributors, with no controlled comparison of company teams. Use separate, explicitly labelled sample records for the company demo.
