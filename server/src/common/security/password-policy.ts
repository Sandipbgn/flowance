import { registerDecorator, ValidationArguments, ValidationOptions } from 'class-validator';

// Top passwords (>=8 chars; shorter ones fail the length rule anyway).
const COMMON = new Set(
  `password password1 password12 password123 password1234 12345678 123456789 1234567890 12345678910 qwertyui qwerty123 qwertyuiop
1q2w3e4r 1q2w3e4r5t 1qaz2wsx iloveyou iloveyou1 admin123 administrator welcome1 welcome123 letmein1 letmein123 monkey123 dragon123
football1 baseball1 superman1 trustno1 sunshine1 princess1 abc12345 abcd1234 abcdefgh abcd12345 qazwsxedc zaq12wsx passw0rd
p@ssw0rd p@ssword password! changeme changeme1 default123 111111111 11111111 00000000 88888888 987654321 123123123 123321123
123456789a 1234qwer asdfghjk asdfghjkl asdf1234 zxcvbnm1 zxcvbnm123 master123 shadow123 michael1 jennifer1 jordan123 harley123
starwars1 pokemon1 whatever1 freedom1 mustang1 computer1 internet1 samsung1 flower123 batman123 test1234 testing123 guest1234
login123 secret123 secretpassword hello123 hello1234 helloworld iloveyou2 myspace1 liverpool1 chocolate1 charlie1 summer123 winter123
flowance flowance1 flowance123 nepal1234 kathmandu`
    .split(/\s+/)
    .filter(Boolean),
);

/** Returns a human error, or null when the password is acceptable. */
export function passwordProblem(password: string, email?: string): string | null {
  if (password.length < 8) return 'password must be at least 8 characters';
  // bcrypt silently ignores bytes past 72, so reject instead of truncating.
  if (Buffer.byteLength(password, 'utf8') > 72) return 'password must be at most 72 bytes';
  const lower = password.toLowerCase();
  if (COMMON.has(lower)) return 'password is too common';
  const local = email?.split('@')[0]?.toLowerCase();
  if (local && local.length >= 3 && lower.includes(local)) return 'password must not contain your email name';
  return null;
}

/** DTO decorator; uses the sibling `email` field when the DTO has one. */
export function IsAcceptablePassword(options?: ValidationOptions) {
  return (object: object, propertyName: string) =>
    registerDecorator({
      name: 'isAcceptablePassword',
      target: object.constructor,
      propertyName,
      options,
      validator: {
        validate: (v: unknown, a: ValidationArguments) =>
          typeof v === 'string' && passwordProblem(v, (a.object as { email?: string }).email) === null,
        defaultMessage: (a: ValidationArguments) =>
          (typeof a.value === 'string' && passwordProblem(a.value, (a.object as { email?: string }).email)) ||
          'password is invalid',
      },
    });
}

/** Byte-length cap for fields that go straight into bcrypt (login, delete account). */
export function MaxBytes(max: number, options?: ValidationOptions) {
  return (object: object, propertyName: string) =>
    registerDecorator({
      name: 'maxBytes',
      target: object.constructor,
      propertyName,
      options: { message: `${propertyName} must be at most ${max} bytes`, ...options },
      validator: { validate: (v: unknown) => typeof v === 'string' && Buffer.byteLength(v, 'utf8') <= max },
    });
}
