import 'reflect-metadata';
import { INestApplication, Module } from '@nestjs/common';
import { APP_GUARD, NestFactory } from '@nestjs/core';
import { AccountController } from './account';
import { AdminController } from './admin';
import { AuthController, DevOtpSender, OtpSender } from './auth';
import { CarriersController } from './carriers';
import { Config } from './config';
import { Db } from './db';
import { FilesController } from './files';
import { AuthGuard } from './http';
import {
  DevPayController, FakePaymentProvider, PaymentProvider, PaymentsController, PaymentsService,
} from './payments';
import { ShipmentsController } from './shipments.controller';
import { ShipmentsService } from './shipments.service';

@Module({})
class AppModule {}

export async function createApp(config: Config, db: Db): Promise<INestApplication> {
  if (!config.devMode) throw new Error('No SMS or payment company is connected yet, so only DEV_MODE=1 can run');
  const app = await NestFactory.create({
    module: AppModule,
    controllers: [
      AccountController, AuthController, FilesController, CarriersController, ShipmentsController, PaymentsController,
      AdminController, DevPayController,
    ],
    providers: [
      ShipmentsService, PaymentsService,
      { provide: Config, useValue: config },
      { provide: Db, useValue: db },
      { provide: OtpSender, useClass: DevOtpSender },
      { provide: PaymentProvider, useValue: new FakePaymentProvider(config.secret) },
      { provide: APP_GUARD, useClass: AuthGuard },
    ],
  }, { rawBody: true, logger: ['error', 'warn'] });
  // The phone apps don't need this; browsers do, for the admin site.
  const local = /^http:\/\/(localhost|127\.0\.0\.1):\d+$/;
  app.enableCors({
    origin: [...config.webOrigins, ...(config.devMode ? [local] : [])],
    allowedHeaders: ['authorization', 'content-type'],
    maxAge: 3600,
  });
  return app;
}
