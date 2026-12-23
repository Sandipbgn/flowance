import { Controller, Get, Query, Request } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { IsIn, IsInt, IsOptional, Max, Min } from 'class-validator';
import { IsoDate } from '../../common/dto/iso-date';
import { Protected } from '../../common/protected.decorator';
import { AnalyticsService } from './analytics.service';
import type { Period } from '../../common/period';

class DashboardQueryDto {
  /** Both or neither; at most 5 years apart. */
  @IsOptional() @IsoDate() from?: string;
  @IsOptional() @IsoDate() to?: string;
}

class ReportQueryDto {
  @IsIn(['daily', 'weekly', 'monthly', 'yearly']) period: Period;
  /** Any date inside the wanted period; defaults to today. */
  @IsOptional() @IsoDate() date?: string;
}

class MonthQueryDto {
  @Type(() => Number) @IsInt() @Min(2000) @Max(2200) year: number;
  @Type(() => Number) @IsInt() @Min(1) @Max(12) month: number;
}

@ApiTags('Dashboard, reports & insights')
@Protected()
@Controller()
export class AnalyticsController {
  constructor(private readonly service: AnalyticsService) {}

  @Get('dashboard')
  dashboard(@Request() req, @Query() q: DashboardQueryDto) {
    return this.service.dashboard(req.user.id, q.from, q.to);
  }

  @Get('reports/summary')
  report(@Request() req, @Query() q: ReportQueryDto) {
    return this.service.report(req.user.id, q.period, q.date);
  }

  @Get('insights')
  insights(@Request() req) {
    return this.service.insights(req.user.id);
  }

  @Get('analytics/monthly-summary')
  monthlySummary(@Request() req, @Query() q: MonthQueryDto) {
    return this.service.monthlySummary(req.user.id, q.year, q.month);
  }
}
