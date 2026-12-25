import { createClient } from '@aws-amplifygen3/backend-client-js'

// URL and publishable key are injected at build time (see vite.config.js).
// The publishable key is safe in the browser: row-level security decides
// what each visitor can read.
export const backend = createClient(
  import.meta.env.AMPLIFY_BACKEND_URL,
  import.meta.env.AMPLIFY_BACKEND_PUBLISHABLE_KEY,
)
