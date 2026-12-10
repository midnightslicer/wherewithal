require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "a password is required unless signing up with a passkey" do
    user = User.new(first_name: "Kid", email: "kid@example.com")
    assert_not user.valid?
    assert user.errors.include?(:password)

    user.signing_up_with_passkey = true
    assert user.valid?
  end

  test "two-factor setup needs a correct code and returns recovery codes" do
    user = users(:member)
    secret = HearthAuth::Totp.random_secret
    assert_nil user.enable_two_factor!(secret, "000000") unless HearthAuth::Totp.code_at(secret, HearthAuth::Totp.time_step) == "000000"

    codes = user.enable_two_factor!(secret, HearthAuth::Totp.code_at(secret, HearthAuth::Totp.time_step))
    assert_equal HearthAuth.config.recovery_code_count, codes.size
    assert user.two_factor_enabled?
    assert_not_includes user.reload.otp_recovery_codes, codes.first, "only digests are stored"
    assert_not_equal secret, user.read_attribute_before_type_cast(:otp_secret), "the secret is encrypted at rest"
  end

  test "suggested colors avoid ones already used in the budget" do
    budget = budgets(:smiths)
    taken = budget.users.pluck(:color)
    20.times { assert_not_includes taken, User.suggested_color(budget) }
  end

  test "resetting sign-in security clears passkeys and 2FA" do
    user = users(:member)
    secret = HearthAuth::Totp.random_secret
    user.enable_two_factor!(secret, HearthAuth::Totp.code_at(secret, HearthAuth::Totp.time_step))
    user.passkeys.create!(external_id: "abc", public_key: "x", algorithm: -7, name: "Phone")

    user.reset_sign_in_security!
    assert_not user.reload.two_factor_enabled?
    assert_empty user.passkeys
  end
end
