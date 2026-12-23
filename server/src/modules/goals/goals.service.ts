import { BadRequestException, ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { coded } from '../../common/coded-exception';
import { CreateGoalDto, UpdateGoalDto } from './dto/goal.dto';
import { SavingGoal } from './entities/saving-goal.entity';

export const MAX_GOALS = 100;

@Injectable()
export class GoalsService {
  constructor(@InjectRepository(SavingGoal) private readonly repo: Repository<SavingGoal>) {}

  list(userId: string) {
    return this.repo.find({ where: { userId }, order: { targetDate: 'ASC', createdAt: 'ASC', id: 'ASC' } });
  }

  async findOne(userId: string, id: string) {
    const g = await this.repo.findOne({ where: { id, userId } });
    if (!g) throw new NotFoundException(`Goal with ID ${id} not found`);
    return g;
  }

  private async assertNameFree(userId: string, name: string, exceptId?: string) {
    const clash = await this.repo
      .createQueryBuilder('g')
      .where('g.userId = :userId AND lower(g.name) = lower(:name)', { userId, name })
      .andWhere(exceptId ? 'g.id != :exceptId' : '1=1', { exceptId })
      .getExists();
    if (clash) throw coded(ConflictException, 'NAME_TAKEN', 'A goal with this name already exists');
  }

  async create(userId: string, dto: CreateGoalDto) {
    if ((await this.repo.countBy({ userId })) >= MAX_GOALS) throw coded(BadRequestException, 'LIMIT_REACHED', `At most ${MAX_GOALS} goals`);
    await this.assertNameFree(userId, dto.name);
    return this.repo.save(this.repo.create({ ...dto, userId }));
  }

  async update(userId: string, id: string, dto: UpdateGoalDto) {
    const g = await this.findOne(userId, id);
    if (dto.name) await this.assertNameFree(userId, dto.name, id);
    return this.repo.save(Object.assign(g, dto));
  }

  async remove(userId: string, id: string) {
    await this.repo.remove(await this.findOne(userId, id));
  }
}
