# SPRINZEN AI

**A Collaborative Planning-Poker Platform with Machine-Learning-Based Delivery-Time Prediction and Team Recommendation for Agile Projects**

This repository contains the Sprintzen web app and the first research steps for SPRINZEN AI. Teams can already vote on stories, reveal estimates, share notes and move Kanban cards. The [current analytics](src/lib/sprint-analytics.ts) use fixed rules. No trained model or evaluation results are included.

| Area | Implementation |
| --- | --- |
| Web | TanStack Start and Router, React 19, TypeScript, Vite, Tailwind CSS 4 |
| Data and authentication | Supabase Postgres, Auth, Realtime and row-level security (RLS) |
| Research | Python and Jupyter in [ml](ml/README.md). A separate FastAPI service is planned for the ML phase. |

## Run the web app

Use Node.js 22.12+ and npm. Run these commands from the repository root in PowerShell. The copy step preserves an existing local file.

```powershell
npm.cmd ci
if (!(Test-Path .env)) { Copy-Item .env.example .env }
```

Use an isolated development Supabase project with the [migrations](supabase/migrations) applied in filename order. Fill in both URL fields with its API URL and both publishable fields with the same publishable key. The browser reads the `VITE_` fields. Server middleware reads the unprefixed pair.

```powershell
npm.cmd run dev
```

Open the URL printed by Vite. Use `npm.cmd run build` for a production build and `npm.cmd run lint` for ESLint.

The server-side demo provisioner needs `SUPABASE_SERVICE_ROLE_KEY`. A variable called `SUPABASE_SECRET_KEY` is not read automatically by the current server client. Keep elevated keys in the server environment, out of Git and every `VITE_` field. See [Supabase API keys](https://supabase.com/docs/guides/getting-started/api-keys).

**Development data only.** The existing shared demo account has public credentials. Use clearly labelled synthetic company projects and keep it isolated from client data. Before real use, restrict the existing signup role assignment and vote policies. Grant privileged roles from trusted server code. Enforce ballot privacy in the database before relying on the UI reveal.

## Database foundation

Review [the new migration](supabase/migrations/20261225000100_sprinzen_ai_foundation.sql) in a disposable development database first. With a local Supabase stack running, use `supabase migration up --local`, then run [the rollback-only smoke test](supabase/tests/sprinzen_ai_smoke.sql) with a local SQL editor or psql. Regenerate the app's Supabase types from the migrated development schema before wiring up screens.

- A project owner can reuse teams and their rosters across projects. Only the owner can see team rosters, quotations and predictions in the app. Ownership stands in for a company until organization accounts exist.
- Members can record a challenge, its reason and before/after days. A change from 8 to 6 days gives a delta of −2. The app still needs a form to submit each event.
- New vote changes are logged automatically. Members can read their own history and see other votes in history after reveal. The existing live votes table still allows project members to read ballots early. Historical ballots overwritten before migration cannot be recovered. Moving a card records observed work and completion times. Old timestamps stay unknown.
- The owner can quote a low and high price. Each uses `days × daily rate + fixed risk buffer` in one currency. For example, **sample data** of 8–10 days at ₹2,000/day plus ₹500 gives ₹16,500–₹20,500. Pricing uses arithmetic.
- A trusted service can later store a prediction per candidate team and run, with model version and a sample-data flag. The migration adds storage. No team is ranked yet.

## Research sequence

1. [Load TAWOS](ml/README.md), inspect sprint dates and document exclusions. TAWOS records open-source contributors. It cannot establish which company team would have delivered the same work faster.
2. Review architecture and database access, then build the debate and quotation screens.
3. In the ML phase, train on earlier completed sprints and test on later starts. Compare the training median and existing rule first. The rule divides the point total (complexity fallback) by eight points per person per sprint, rounds up to at least one sprint, then multiplies by sprint length. Use only inputs available at planning time and document any proxies.
4. Evaluate logistic regression for delay, then Random Forest and gradient boosting for both targets. Report duration MAE in days and delay precision, recall and F1. Use SHAP to explain predictions. Keep synthetic company demos separate from evaluation.
5. Test the product and service together, then write the paper and deploy.

The base paper is [ForouzeshNejad et al., Electronics 14(13), 2609 (2025)](https://doi.org/10.3390/electronics14132609). Its project outcomes differ from our proposed sprint targets. No direct replication or performance claim is implied.
