import 'package:lahg_validation/lahg_validation.dart';

const _taken = {'ada@example.com'};

final signUp = Field.object(
  {
    'email': Field.email().ruleAsync(
      (email) async => _taken.contains(email) ? 'is already registered' : null,
    ),
    'password': Field.string(min: 8),
    'again': Field.string(),
  },
).refine('again', (v) => v['again'] == v['password'] ? null : 'does not match');

Future<void> main() async {
  for (final input in [
    {'email': 'ada', 'password': 'secret'},
    {'email': 'ada@example.com', 'password': 'long enough', 'again': 'other'},
    {
      'email': 'ada@example.com',
      'password': 'long enough',
      'again': 'long enough',
    },
    {
      'email': ' bob@example.com ',
      'password': 'long enough',
      'again': 'long enough',
    },
  ]) {
    final result = await signUp.validateAsync(input);
    print(result.isValid ? 'welcome, ${result.value['email']}' : result.errors);
  }
}
