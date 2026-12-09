require "test_helper"

class ApiErrorContractTest < ActiveSupport::TestCase
  test "unknown codes and invalid parameter schemas are rejected" do
    assert_raises(ArgumentError) { ApiErrorContract.validate!("errors", "forgotten_code") }
    assert_raises(ArgumentError) { ApiErrorContract.validate!("errors", "text_too_long", count: "50") }
    assert_raises(ArgumentError) { ApiErrorContract.validate!("errors", "text_too_long", secret: "value") }
    assert_equal "text_too_long", ApiErrorContract.validate!("errors", "text_too_long", count: 50)
    errors = ActiveModel::Errors.new(User.new)
    errors.add(:new_field, :blank)
    assert_raises(ArgumentError) { ApiErrorContract.validation_details(errors) }
  end
end
