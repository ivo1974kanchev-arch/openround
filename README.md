# openround — Hire engineers the way they actually work.

Real-world take-home assessments with AI-usage transparency, automated scoring, and ATS integration.

## Quick Start

1. **Clone & install**
   ```bash
   git clone https://github.com/your-org/openround && cd openround
   npm install
   ```
2. **Configure environment**
   ```bash
   cp .env.example .env.local
   # Fill in Supabase, Redis, AWS S3, and Stripe credentials
   ```
3. **Bootstrap the database**
   ```bash
   psql $DATABASE_URL -f schema.sql
   ```
4. **Run locally**
   ```bash
   npm run dev          # Next.js frontend on :3000
   npm run api:dev      # Hono API on :3001
   npm run worker:dev   # BullMQ assessment runner on :3002
   ```

## Environment Variables

| Variable | Description |
|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | Supabase project URL |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Supabase anon/public key |
| `SUPABASE_SERVICE_ROLE_KEY` | Supabase service role key (server-only) |
| `DATABASE_URL` | Direct Postgres connection string |
| `REDIS_URL` | Redis connection URL (Railway) |
| `AWS_ACCESS_KEY_ID` | AWS IAM key for S3 uploads |
| `AWS_SECRET_ACCESS_KEY` | AWS IAM secret |
| `AWS_S3_BUCKET` | S3 bucket name for submission artifacts |
| `AWS_REGION` | AWS region (e.g. `us-east-1`) |
| `STRIPE_SECRET_KEY` | Stripe secret key for billing |
| `STRIPE_WEBHOOK_SECRET` | Stripe webhook signing secret |
| `NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY` | Stripe publishable key |
| `OPENAI_API_KEY` | OpenAI key for AI-usage analysis |
| `ASSESSMENT_RUNNER_URL` | Internal URL of Railway runner service |
| `RUNNER_SECRET` | Shared secret between API and runner |
| `NEXT_PUBLIC_APP_URL` | Public app base URL |

## Deploy Notes

- **Vercel**: deploy `apps/web` (Next.js). Set all `NEXT_PUBLIC_*` + server env vars in project settings.
- **Railway**: deploy `apps/runner` (Hono + BullMQ worker) and provision a Redis plugin. Set `REDIS_URL` and `RUNNER_SECRET`.
- **Supabase**: enable Row Level Security (already in `schema.sql`). Add Supabase Auth redirect URLs for your Vercel domain.
- **AWS S3**: create a private bucket; set a lifecycle policy to expire artifacts after 180 days to control costs.
- **Estimated cost**: ~$180/mo (Vercel Pro + Railway Starter + Supabase Pro + S3 usage).