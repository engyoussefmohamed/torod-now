export class Config {
  constructor(
    readonly databaseUrl: string,
    /** Signs delivery codes and login codes. Changing it voids the codes in use. */
    readonly secret: string,
    readonly uploadDir: string,
    /** Login codes are returned by the API and payments are simulated. */
    readonly devMode: boolean,
    /** Addresses of the admin site, e.g. https://admin.example.com */
    readonly webOrigins: string[] = [],
  ) {}

  static fromEnv(env = process.env): Config {
    const devMode = env.DEV_MODE === '1';
    if (devMode && env.NODE_ENV === 'production') throw new Error('DEV_MODE must be off in production');
    if (!env.DATABASE_URL) throw new Error('DATABASE_URL is missing, see .env.example');
    if ((env.APP_SECRET ?? '').length < 32) throw new Error('APP_SECRET must be at least 32 characters');
    return new Config(env.DATABASE_URL, env.APP_SECRET!, env.UPLOAD_DIR ?? 'uploads', devMode,
      (env.WEB_ORIGINS ?? '').split(',').map((o) => o.trim()).filter(Boolean));
  }
}
