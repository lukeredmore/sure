class AllowLastBusinessDayMonthStartOnFamilies < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :families, name: "month_start_day_range", if_exists: true
    add_check_constraint :families,
      "(month_start_day >= 1 AND month_start_day <= 28) OR month_start_day = -1",
      name: "month_start_day_range"
  end

  def down
    remove_check_constraint :families, name: "month_start_day_range", if_exists: true
    add_check_constraint :families,
      "month_start_day >= 1 AND month_start_day <= 28",
      name: "month_start_day_range"
  end
end
