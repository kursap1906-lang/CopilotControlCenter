import { z } from 'zod';

const configSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().min(1).max(65535).default(3000),
  HOST: z.string().default('0.0.0.0'),
  DEPLOYMENT_STANDBY: z.enum(['true', 'false']).default('false').transform(value => value === 'true'),
  DEPLOYMENT_STATE_FILE: z.string().min(1).optional(),
  DATABASE_URL: z.url(),
  APP_ORIGIN: z.url().default('http://127.0.0.1:3000'),
  PUBLIC_API_URL: z.url().default('http://127.0.0.1:3000'),
  EDITOR_URL: z.url().refine((value) => new URL(value).protocol === 'https:').optional(),
  ONLYOFFICE_URL: z.url().refine((value) => new URL(value).protocol === 'https:').optional(),
  ONLYOFFICE_APP_URL: z.url().optional(),
  ONLYOFFICE_INTERNAL_URL: z.url().optional(),
  ONLYOFFICE_JWT_SECRET: z.string().min(32).optional(),
  GITHUB_CLIENT_ID: z.string().min(1).optional(),
  GITHUB_CLIENT_SECRET: z.string().min(1).optional(),
  GITHUB_WEBHOOK_SECRET: z.string().min(32).optional(),
  APP_ENCRYPTION_KEY: z.string().optional(),
  ADMIN_EMAILS: z.string().default('').transform(value =>
    [...new Set(value.split(',').map(email => email.trim().toLowerCase()).filter(Boolean))],
  ).pipe(z.array(z.email())),
  VAPID_PUBLIC_KEY: z.string().regex(/^[A-Za-z0-9_-]{87}$/).optional(),
  VAPID_PRIVATE_KEY: z.string().regex(/^[A-Za-z0-9_-]{43}$/).optional(),
  VAPID_SUBJECT: z.string().refine(value =>
    value.startsWith('mailto:') || (z.url().safeParse(value).success && new URL(value).protocol === 'https:'),
  ).optional(),
  SMTP_HOST: z.string().min(1).optional(),
  SMTP_PORT: z.coerce.number().int().refine(value => value === 465 || value === 587).optional(),
  SMTP_USER: z.string().min(1).optional(),
  SMTP_PASSWORD: z.string().min(1).optional(),
  SMTP_FROM: z.email().optional(),
  DISCORD_CLIENT_ID: z.string().min(1).optional(),
  DISCORD_CLIENT_SECRET: z.string().min(1).optional(),
  DISCORD_BOT_TOKEN: z.string().min(1).optional(),
  TELEGRAM_BOT_TOKEN: z.string().regex(/^\d{6,}:[A-Za-z0-9_-]{20,}$/).optional(),
  TELEGRAM_BOT_USERNAME: z.string().regex(/^[A-Za-z0-9_]{5,32}$/).optional(),
  TELEGRAM_WEBHOOK_SECRET: z.string().regex(/^[A-Za-z0-9_-]{32,}$/).optional(),
  OPENAI_API_KEY: z.string().trim().min(1).optional(),
  OPENROUTER_API_KEY: z.string().trim().min(1).optional(),
  OPENROUTER_MANAGEMENT_KEY: z.string().trim().min(1).optional(),
  AI_ENABLED: z.enum(['true', 'false']).default('false').transform(value => value === 'true'),
  VIRUSTOTAL_API_KEY: z.string().trim().min(1).optional(),
  VIRUSTOTAL_REQUESTS_PER_MINUTE: z.coerce.number().int().min(1).max(10000).default(4),
  OPENAI_ANALYSIS_ENABLED: z.enum(['true', 'false']).default('false').transform((value) => value === 'true'),
  SDK_METADATA_ENABLED: z.enum(['true', 'false']).default('false').transform((value) => value === 'true'),
  SDK_TASK_EXECUTION_ENABLED: z.enum(['true', 'false']).default('false').transform((value) => value === 'true'),
}).superRefine((config, context) => {
  if ((config.AI_ENABLED || config.OPENAI_ANALYSIS_ENABLED) && !config.OPENROUTER_API_KEY) {
    context.addIssue({ code: 'custom', path: ['OPENROUTER_API_KEY'], message: 'Enabled AI requires an OpenRouter API key. OpenAI keys are not accepted.' });
  }
  const optionalGroups = [
    ['VAPID_PUBLIC_KEY', 'VAPID_PRIVATE_KEY'],
    ['SMTP_HOST', 'SMTP_PORT', 'SMTP_USER', 'SMTP_PASSWORD', 'SMTP_FROM'],
    ['DISCORD_CLIENT_ID', 'DISCORD_CLIENT_SECRET'],
    ['TELEGRAM_BOT_TOKEN', 'TELEGRAM_BOT_USERNAME', 'TELEGRAM_WEBHOOK_SECRET'],
  ] as const;
  for (const group of optionalGroups) {
    if (group.some(key => config[key]) && group.some(key => !config[key])) {
      for (const key of group) {
        if (!config[key]) context.addIssue({
          code: 'custom',
          path: [key],
          message: `Configure all ${group.join(', ')} values together.`,
        });
      }
    }
  }
  if ((config.VAPID_PUBLIC_KEY || config.VAPID_PRIVATE_KEY) && !config.VAPID_SUBJECT) {
    context.addIssue({
      code: 'custom',
      path: ['VAPID_SUBJECT'],
      message: 'VAPID_SUBJECT is required when Web Push is configured.',
    });
  }
  const onlyOfficeValues = [
    config.ONLYOFFICE_URL,
    config.ONLYOFFICE_APP_URL,
    config.ONLYOFFICE_INTERNAL_URL,
    config.ONLYOFFICE_JWT_SECRET,
  ];
  if (onlyOfficeValues.some(Boolean) && onlyOfficeValues.some((value) => !value)) {
    for (const [index, value] of onlyOfficeValues.entries()) {
      if (!value) {
        context.addIssue({
          code: 'custom',
          path: [['ONLYOFFICE_URL', 'ONLYOFFICE_APP_URL', 'ONLYOFFICE_INTERNAL_URL', 'ONLYOFFICE_JWT_SECRET'][index]],
          message: 'Configure all ONLYOFFICE settings together.',
        });
      }
    }
  }
  for (const key of ['ONLYOFFICE_URL', 'ONLYOFFICE_APP_URL', 'ONLYOFFICE_INTERNAL_URL'] as const) {
    const value = config[key];
    if (!value) continue;
    const url = new URL(value);
    if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password ||
        url.search || url.hash || (url.pathname !== '/' && url.pathname !== '')) {
      context.addIssue({
        code: 'custom',
        path: [key],
        message: 'ONLYOFFICE service URLs must be root URLs without credentials, query, or fragment.',
      });
    }
  }
  if (config.NODE_ENV !== 'production') return;

  const appHost = new URL(config.APP_ORIGIN).hostname;
  const editor = config.EDITOR_URL ? new URL(config.EDITOR_URL) : undefined;
  if (editor && (editor.hostname !== `editor.${appHost}` || !editor.pathname.startsWith('/editor'))) {
    context.addIssue({
      code: 'custom',
      path: ['EDITOR_URL'],
      message: 'Production editor URL must use the editor subdomain and /editor path.',
    });
  }
  const onlyOffice = config.ONLYOFFICE_URL ? new URL(config.ONLYOFFICE_URL) : undefined;
  if (onlyOffice && (onlyOffice.hostname !== `office.${appHost}` ||
      onlyOffice.pathname !== '/' || onlyOffice.search || onlyOffice.hash)) {
    context.addIssue({
      code: 'custom',
      path: ['ONLYOFFICE_URL'],
      message: 'Production ONLYOFFICE URL must use the office subdomain at the root path.',
    });
  }
});

export type AppConfig = z.infer<typeof configSchema>;

export function parseConfig(environment: NodeJS.ProcessEnv = process.env): AppConfig {
  return configSchema.parse(environment);
}