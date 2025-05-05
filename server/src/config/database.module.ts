import { Module } from '@nestjs/common';
import { TypeOrmModule } from '@nestjs/typeorm';
import { ConfigModule, ConfigService } from '@nestjs/config';
import { environment } from './environment.config';

// Make crypto available globally
global.crypto = require('crypto');

@Module({
  imports: [
    TypeOrmModule.forRootAsync({
      imports: [ConfigModule],
      inject: [ConfigService],
      useFactory: (configService: ConfigService) => ({
        type: environment.database.type as 'postgres',
        host: environment.database.host,
        port: environment.database.port,
        username: environment.database.username,
        password: environment.database.password,
        database: environment.database.database,
        entities: [__dirname + '/../**/*.entity{.ts,.js}'],
        synchronize: environment.database.synchronize,
        logging: environment.database.logging,
      }),
    }),
  ],
})
export class DatabaseModule {}
