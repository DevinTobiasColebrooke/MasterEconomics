# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be idempotent so that it can be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).

# Instrument Types: 10=Note, 20=Bond, 30=Check, 40=Bank Deposit
[ 10, 20, 30, 40 ].each do |internal_code|
  InstrumentRegistry.find_or_create_by!(internal_code: internal_code)
end

# Liquidity Classes: 10=Demand Deposit, 20=Revolving, 30=Fixed Term
[ 10, 20, 30 ].each do |internal_code|
  LiquidityClassRegistry.find_or_create_by!(internal_code: internal_code)
end

# Account Directions: 1=Right of Action, 2=Duty to Pay
[ 1, 2 ].each do |internal_code|
  AccountDirectionRegistry.find_or_create_by!(internal_code: internal_code)
end
