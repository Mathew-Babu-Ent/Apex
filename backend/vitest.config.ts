import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    env: {
      // Allow legacy integration test fixtures to bootstrap test companies via /register-company.
      // Option A production lockdown is explicitly verified in tests/unit/option-a-onboarding.test.ts.
      ALLOW_PUBLIC_REGISTRATION: 'true',
    },
  },
});
