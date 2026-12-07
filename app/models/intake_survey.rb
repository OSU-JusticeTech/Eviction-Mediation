class IntakeSurvey
  YES_NO_UNSURE = [ "Yes", "No", "I’m not sure" ].freeze
  UNSURE = YES_NO_UNSURE.last
  TENANT_RENT_ISSUES = [
    "Past-due rent or an upcoming late payment",
    "Disagreement about rent, fees, or payments"
  ].freeze
  ISSUES = (TENANT_RENT_ISSUES + [
    "Repairs or unsafe living conditions",
    "Disagreement about lease rules, including guests, occupants, or the condition of the home",
    "Property damage",
    "Noise or disturbances",
    "Allegations of illegal activity",
    "Lease ending or renewal",
    "Other",
    UNSURE
  ]).freeze
  OUTCOMES = [
    "Discuss a payment plan",
    "Resolve a disagreement about rent, fees, or payments",
    "Address repairs or living conditions",
    "Discuss lease rules or another concern",
    "Arrange a move-out",
    "Something else",
    "I’m not sure yet"
  ].freeze
  MONEY = { money: [ "Yes" ] }.freeze
  TENANT_RENT = MONEY.merge(issues: TENANT_RENT_ISSUES).freeze
  LANDLORD_RENT = MONEY.merge(payment_categories: [ "Rent" ]).freeze
  ESCROW_HELP = "Rent escrow means depositing your rent with the court instead of paying it directly to your landlord while certain housing problems are being addressed."

  Question = Struct.new(:key, :label, :kind, :options, :help, :show_if, :required, :unsure, :placeholder, :date_label,
    keyword_init: true) do
    def initialize(key, label, kind: :text, options: nil, help: nil, show_if: {}, required: false,
                   unsure: false, placeholder: nil, date_label: nil)
      super(key:, label:, kind:, options:, help:, show_if:, required:, unsure:, placeholder:, date_label:)
      freeze
    end

    def visible?(answers)
      show_if.all? { |key, choices| (Array(answers[key.to_s]) & choices).any? }
    end

    def unsure_key
      "#{key}_unsure"
    end

    def date_key
      "#{key}_date"
    end
  end

  def self.permit_answers(submission, questions)
    answers = submission[:survey_answers]
    unless answers.is_a?(ActionController::Parameters)
      raise ActionController::BadRequest, "Invalid intake survey answers"
    end

    fields = questions.flat_map do |question|
      case question.kind
      when :issues, :checkboxes
        [ { question.key => [] } ]
      else
        fields = [ question.key ]
        fields << question.unsure_key if question.unsure
        fields << question.date_key if question.date_label
        fields
      end
    end

    answers.permit(*fields).to_h
  end

  ISSUES_QUESTION = Question.new(:issues, "What issues would you like help resolving?", kind: :issues,
    options: ISSUES, help: "Select all that apply.", required: true)
  NARRATIVE = Question.new(:narrative, "What happened, and what would you like to resolve?", kind: :textarea,
    help: "Please share your perspective and any concerns you would like to discuss.")
  MONEY_QUESTIONS = [
    Question.new(:money, "Does this dispute involve a payment or a disagreement about money?", kind: :radio,
      options: YES_NO_UNSURE, help: "This could include rent, fees, repair costs, or property damage.", required: true),
    Question.new(:possible_money, "Please share anything you know about a possible payment or money issue.",
      kind: :textarea, show_if: { money: [ UNSURE ] })
  ].freeze

  TENANT = [
    ISSUES_QUESTION,
    NARRATIVE,
    Question.new(:outcomes, "What would you like to happen to resolve this issue?", kind: :checkboxes,
      options: [ "Stay in my home", *OUTCOMES ],
      help: "Select all that apply. These are your starting preferences. You can discuss other options during negotiation with the other party and/or mediation if you decide to involve a mediator."),
    Question.new(:other_outcome, "Something else", kind: :textarea, show_if: { outcomes: [ "Something else" ] }),
    *MONEY_QUESTIONS,
    Question.new(:housing_assistance, "Do you receive help paying your rent through Section 8 or another housing assistance program?",
      kind: :radio, options: YES_NO_UNSURE, show_if: TENANT_RENT),
    Question.new(:monthly_rent, "How much rent are you responsible for paying each month?", kind: :money,
      help: "If a housing assistance program pays part of your rent, enter only the amount you are responsible for paying.",
      show_if: TENANT_RENT, unsure: true),
    Question.new(:regular_rent_due, "When is your regular rent due?", placeholder: "e.g., the first day of each month",
      show_if: TENANT_RENT, unsure: true),
    Question.new(:past_due_rent, "How much does your landlord say you owe in past-due rent?", kind: :money,
      help: "You can check your rental portal, a notice from your landlord, or rent statement. Enter the amount claimed, even if you disagree with it.",
      show_if: TENANT_RENT, unsure: true),
    Question.new(:rental_periods, "Which months or rental periods does that amount cover?",
      show_if: TENANT_RENT, unsure: true),
    Question.new(:disagreement, "Do you disagree with any part of that amount?", kind: :radio,
      options: YES_NO_UNSURE, show_if: TENANT_RENT),
    Question.new(:disagreement_details, "If yes, please explain. For example, a payment may be missing, or the balance may include charges you disagree with.",
      kind: :textarea, show_if: TENANT_RENT.merge(disagreement: [ "Yes" ])),
    Question.new(:escrow, "Have you deposited rent with the court through a rent escrow case?", kind: :radio,
      options: YES_NO_UNSURE, help: ESCROW_HELP, show_if: TENANT_RENT),
    Question.new(:escrow_details, "If yes, please provide the court name, case number, and amount currently deposited, if you know them.",
      kind: :textarea, show_if: TENANT_RENT.merge(escrow: [ "Yes" ])),
    Question.new(:payment_amount, "If you want to discuss a payment plan, how much could you pay toward the disputed balance, and when?",
      kind: :money, date_label: "Date", unsure: true, show_if: MONEY,
      help: "It’s okay to enter “0” or select “I’m not sure.” This answer is a starting point for discussion, not a promise to pay.")
  ].freeze

  LANDLORD = [
    ISSUES_QUESTION,
    NARRATIVE,
    Question.new(:outcomes, "What would you like to happen to resolve this issue?", kind: :checkboxes,
      options: [ "Resolve the issue so the tenant can stay", "Receive payment", *OUTCOMES ],
      help: "Select all that apply. These are your starting preferences. You can discuss other options during negotiation with the other party or mediation if a mediator is requested."),
    Question.new(:other_outcome, "Something else", kind: :textarea, show_if: { outcomes: [ "Something else" ] }),
    Question.new(:signing_authority, "Can you approve and sign an agreement for the landlord or property owner?",
      kind: :radio, options: [ "Yes", "I need someone else’s approval", UNSURE ]),
    Question.new(:approver, "Who else may need to approve the agreement?", kind: :textarea,
      help: "Please provide their name and role, if known.", show_if: { signing_authority: [ "I need someone else’s approval", UNSURE ] }),
    *MONEY_QUESTIONS,
    Question.new(:payment_categories, "What is the payment or money disagreement about?", kind: :checkboxes,
      options: [ "Rent", "Fees or other charges", "Repair costs or property damage", "Other" ],
      help: "Select all that apply.", show_if: MONEY, required: true),
    Question.new(:other_payment, "Other", kind: :textarea, show_if: MONEY.merge(payment_categories: [ "Other" ])),
    Question.new(:amount_discussed, "How much money are you requesting or discussing?", kind: :money,
      help: "Enter the amount even if the tenant disagrees with it.", show_if: MONEY, unsure: true),
    Question.new(:amount_details, "What does that amount include?", kind: :textarea, show_if: MONEY,
      help: "Please separate rent from fees or other charges, if applicable. If you are discussing a payment to the tenant, explain that here."),
    Question.new(:housing_assistance, "Does a housing assistance program, such as Section 8, pay part of the rent?",
      kind: :radio, options: YES_NO_UNSURE, show_if: LANDLORD_RENT),
    Question.new(:monthly_rent, "How much rent is the tenant responsible for paying each month?", kind: :money,
      help: "If a housing assistance program pays part of the rent, enter only the tenant’s portion.",
      show_if: LANDLORD_RENT, unsure: true),
    Question.new(:regular_rent_due, "When is the tenant’s regular rent due?", placeholder: "For example, the first day of each month",
      show_if: LANDLORD_RENT, unsure: true),
    Question.new(:past_due_rent, "How much past-due rent are you requesting from the tenant?", kind: :money,
      help: "Please check your records or rental portal. Enter rent only. List fees or other charges separately in your explanation above.",
      show_if: LANDLORD_RENT, unsure: true),
    Question.new(:rental_periods, "Which months or rental periods does that amount cover?",
      show_if: LANDLORD_RENT, unsure: true),
    Question.new(:disagreement, "Are you aware of any disagreement about that amount or payments that may not be reflected in your records?",
      kind: :radio, options: YES_NO_UNSURE, show_if: LANDLORD_RENT),
    Question.new(:disagreement_details, "If yes, please explain.", kind: :textarea, show_if: LANDLORD_RENT.merge(disagreement: [ "Yes" ])),
    Question.new(:escrow, "To your knowledge, has the tenant deposited rent with the court through a rent escrow case?",
      kind: :radio, options: YES_NO_UNSURE, help: ESCROW_HELP, show_if: LANDLORD_RENT),
    Question.new(:escrow_details, "If yes, please provide the court name, case number, and amount currently deposited, if known.",
      kind: :textarea, show_if: LANDLORD_RENT.merge(escrow: [ "Yes" ])),
    Question.new(:payment_plan, "If you are requesting payment, would you consider a payment plan?", kind: :radio,
      options: [ "Yes", "No", "It depends", UNSURE, "I’m not requesting payment" ], show_if: MONEY,
      help: "Your answer is a starting point for discussion, not a commitment to accept a plan."),
    Question.new(:payment_arrangements, "If you would like, explain what payment arrangements you would consider.",
      kind: :textarea, show_if: MONEY)
  ].freeze
end
