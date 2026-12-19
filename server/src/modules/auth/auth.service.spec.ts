import { UnauthorizedException } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { AuthService } from './auth.service';
import { environment } from '../../config/environment.config';

describe('AuthService.refresh', () => {
  const jwt = new JwtService({});
  const user = { id: 'u1', email: 'a@b.c', firstName: 'A', lastName: 'B', isActive: true, isEmailVerified: false };
  const repo = (u: unknown) => ({ findOne: async () => u }) as any;

  it('exchanges a valid refresh token for new tokens', async () => {
    const rt = jwt.sign({ sub: 'u1' }, { secret: environment.jwtRefreshSecret, expiresIn: '1h' });
    const res = await new AuthService(repo(user), jwt).refresh(rt);
    expect(res.token && res.refreshToken).toBeTruthy();
  });
  it('rejects an access token, garbage, and inactive users', async () => {
    const at = jwt.sign({ sub: 'u1' }, { secret: environment.jwtSecret, expiresIn: '1h' });
    const rt = jwt.sign({ sub: 'u1' }, { secret: environment.jwtRefreshSecret, expiresIn: '1h' });
    await expect(new AuthService(repo(user), jwt).refresh(at)).rejects.toThrow(UnauthorizedException);
    await expect(new AuthService(repo(user), jwt).refresh('garbage')).rejects.toThrow(UnauthorizedException);
    await expect(new AuthService(repo({ ...user, isActive: false }), jwt).refresh(rt)).rejects.toThrow(UnauthorizedException);
  });
});
