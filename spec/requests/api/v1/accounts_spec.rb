# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Accounts', type: :request do
  let(:family) do
    Family.create!(
      name: 'API Family',
      currency: 'USD',
      locale: 'en',
      date_format: '%m-%d-%Y'
    )
  end

  let(:user) do
    family.users.create!(
      email: 'api-user@example.com',
      password: 'password123',
      password_confirmation: 'password123'
    )
  end

  let(:api_key) do
    key = ApiKey.generate_secure_key
    ApiKey.create!(
      user: user,
      name: 'API Docs Key',
      key: key,
      scopes: %w[read_write],
      source: 'web'
    )
  end

  let(:api_key_without_read_scope) do
    key = ApiKey.generate_secure_key
    # Valid persisted API keys can only be read/read_write; this intentionally
    # bypasses validations to document the runtime insufficient-scope response.
    ApiKey.new(
      user: user,
      name: 'No Read Docs Key',
      key: key,
      display_key: key,
      scopes: %w[write],
      source: 'web'
    ).tap { |api_key| api_key.save!(validate: false) }
  end

  let(:'X-Api-Key') { api_key.plain_key }

  let!(:checking_account) do
    Account.create!(
      family: family,
      owner: user,
      name: 'Checking Account',
      balance: 1500.50,
      currency: 'USD',
      accountable: Depository.create!
    )
  end

  let!(:savings_account) do
    Account.create!(
      family: family,
      owner: user,
      name: 'Savings Account',
      balance: 10000.00,
      currency: 'USD',
      accountable: Depository.create!
    )
  end

  let!(:credit_card) do
    Account.create!(
      family: family,
      owner: user,
      name: 'Credit Card',
      balance: -500.00,
      currency: 'USD',
      accountable: CreditCard.create!
    )
  end

  path '/api/v1/accounts' do
    get 'List accounts' do
      tags 'Accounts'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'
      parameter name: :page, in: :query, type: :integer, required: false,
                description: 'Page number (default: 1)'
      parameter name: :per_page, in: :query, type: :integer, required: false,
                description: 'Items per page (default: 25, max: 100)'
      parameter name: :include_disabled, in: :query, type: :boolean, required: false,
                description: 'Include disabled accounts in the response. Defaults to false.'

      response '200', 'accounts listed' do
        schema '$ref' => '#/components/schemas/AccountCollection'

        run_test!
      end

      response '200', 'accounts paginated' do
        schema '$ref' => '#/components/schemas/AccountCollection'

        let(:page) { 1 }
        let(:per_page) { 2 }

        run_test!
      end
    end
    post 'Create a manual account' do
      tags 'Accounts'
      security [ { apiKeyAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[account],
        properties: {
          account: {
            type: :object,
            properties: {
              name: { type: :string },
              balance: { type: :number, description: 'Balance in major units. Liabilities are positive amounts owed.' },
              balance_cents: { type: :integer, description: 'Alternative to balance, in the currency minor unit.' },
              currency: { type: :string, description: 'ISO currency code. Defaults to the family currency.' },
              account_type: { type: :string, enum: %w[depository investment crypto property vehicle other_asset credit_card loan other_liability] },
              opening_balance_date: { type: :string, format: :date },
              subtype: { type: :string, nullable: true, description: 'Subtype valid for the account type, e.g. checking or savings for depository.' },
              institution_name: { type: :string },
              institution_domain: { type: :string },
              notes: { type: :string },
              exclude_from_reports: { type: :boolean }
            }
          }
        }
      }

      response '201', 'account created' do
        schema '$ref' => '#/components/schemas/AccountDetail'

        let(:body) { { account: { name: 'New Checking', balance_cents: 1189, currency: 'USD', account_type: 'depository', subtype: 'checking' } } }

        run_test!
      end

      response '422', 'validation failed' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:body) { { account: { name: 'Unknown', account_type: 'piggy_bank' } } }

        run_test!
      end
    end
  end

  path '/api/v1/accounts/{id}' do
    parameter name: :id, in: :path, required: true, description: 'Account ID',
              schema: { type: :string, format: :uuid }

    get 'Retrieve an account' do
      tags 'Accounts'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'
      parameter name: :include_disabled, in: :query, type: :boolean, required: false,
                description: 'Allow retrieving a disabled account. Defaults to false.'

      let(:id) { checking_account.id }

      response '200', 'account retrieved' do
        schema '$ref' => '#/components/schemas/AccountDetail'

        run_test!
      end

      response '401', 'unauthorized' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:id) { checking_account.id }
        let(:'X-Api-Key') { nil }

        run_test!
      end

      response '403', 'insufficient scope' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:id) { checking_account.id }
        let(:'X-Api-Key') { api_key_without_read_scope.plain_key }

        run_test!
      end

      response '404', 'account not found' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:id) { SecureRandom.uuid }

        run_test!
      end
    end

    patch 'Update an account' do
      tags 'Accounts'
      security [ { apiKeyAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'

      let(:id) { checking_account.id }

      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[account],
        properties: {
          account: {
            type: :object,
            properties: {
              name: { type: :string },
              balance: { type: :number, description: 'Balance in major units. Liabilities are positive amounts owed.' },
              balance_cents: { type: :integer, description: 'Alternative to balance, in the currency minor unit.' },
              subtype: { type: :string, nullable: true, description: 'Subtype valid for the account type, e.g. checking or savings for depository.' },
              institution_name: { type: :string },
              institution_domain: { type: :string },
              notes: { type: :string },
              exclude_from_reports: { type: :boolean }
            }
          }
        }
      }

      response '200', 'account updated' do
        schema '$ref' => '#/components/schemas/AccountDetail'

        let(:body) { { account: { name: 'Renamed Checking', balance_cents: 13190 } } }

        run_test!
      end

      response '404', 'account not found' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:id) { SecureRandom.uuid }
        let(:body) { { account: { name: 'Renamed Checking' } } }

        run_test!
      end

      response '422', 'validation failed' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:body) { { account: { balance: 'abc' } } }

        run_test!
      end
    end

    delete 'Delete a manual account' do
      tags 'Accounts'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'

      let(:id) { savings_account.id }

      response '200', 'account scheduled for deletion' do
        schema '$ref' => '#/components/schemas/DeleteResponse'

        run_test!
      end

      response '404', 'account not found' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:id) { SecureRandom.uuid }

        run_test!
      end
    end
  end
end
