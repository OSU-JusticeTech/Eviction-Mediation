require "test_helper"

class LandlordIntakeQuestionsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @landlord = users(:landlord1)
    @tenant = users(:tenant1)
    @conversation = primary_message_groups(:one)
  end

  VALID_INTAKE_PARAMS = {
    Reason: [ "Failure to Pay Rent" ],
    LandlordDescribeCause: "Tenant has not paid for two months",
    DesiredOutcome: "Receive Payment",
    AmountClaimed: 2000,
    MonthlyRent: 1000,
    DateDue: Date.today.to_s,
    AcceptPaymentPlan: "false"
  }.freeze

  UPDATED_ANSWERS = {
    issues: [ "Property damage" ],
    narrative: "Damage to the door",
    outcomes: [ "Receive payment", "Discuss a payment plan" ],
    signing_authority: "Yes",
    money: "No"
  }.freeze

  test "renders every landlord prompt in document order" do
    log_in_as(@landlord)
    get new_landlord_intake_question_path(conversation_id: @conversation.ConversationID)

    assert_select ".intake-question-card > fieldset" do |questions|
      assert_equal %w[issues narrative outcomes other_outcome signing_authority approver money possible_money
        payment_categories other_payment amount_discussed amount_details housing_assistance monthly_rent
        regular_rent_due past_due_rent rental_periods disagreement disagreement_details escrow escrow_details
        payment_plan payment_arrangements], questions.map { |node| node["data-key"] }
      questions.each { |question| assert_select question, "h3.intake-question-label", count: 1 }
    end
    assert_select "#survey_payment_categories + #survey_other_payment[hidden][disabled]"
  end

  test "persists the complete landlord rent branch and the unsure approval explanation" do
    log_in_as(@landlord)
    answers = UPDATED_ANSWERS.merge(
      outcomes: [ "Something else" ], other_outcome: "Correct the ledger",
      signing_authority: "I’m not sure", approver: "Jo, property owner",
      money: "Yes", payment_categories: [ "Rent", "Other" ], other_payment: "Key replacement",
      amount_discussed: "925.25", amount_details: "Rent and a key replacement",
      housing_assistance: "Yes", monthly_rent: "450.25", regular_rent_due: "The first",
      past_due_rent: "900.50", rental_periods: "October and November", disagreement: "Yes",
      disagreement_details: "Credit omitted", escrow: "Yes", escrow_details: "Case 123, $450 deposited",
      payment_plan: "It depends", payment_arrangements: "Two installments"
    )

    post landlord_intake_questions_path(conversation_id: @conversation.ConversationID),
      params: { landlord_intake_question: { survey_answers: answers } }

    assert_redirected_to messages_path
    assert_equal answers.stringify_keys, @conversation.reload.landlord_intake_question.survey_answers
  end

  test "allows landlord no and discards financial values even when posted directly" do
    log_in_as(@landlord)
    post landlord_intake_questions_path(conversation_id: @conversation.ConversationID),
      params: { landlord_intake_question: { survey_answers: UPDATED_ANSWERS.merge(
        payment_categories: [ "Rent" ], amount_discussed: "-100", payment_plan: "Yes", possible_money: "Inactive note"
      ) } }

    assert_redirected_to messages_path
    assert_equal UPDATED_ANSWERS.stringify_keys, @conversation.reload.landlord_intake_question.survey_answers
  end

  test "saves a non-rent payment dispute and ignores submitted rent and approval answers" do
    log_in_as(@landlord)
    answers = UPDATED_ANSWERS.merge(
      money: "Yes", payment_categories: [ "Repair costs or property damage", "Other" ],
      other_payment: "Replacement keys", amount_discussed_unsure: "1", amount_discussed: "100",
      amount_details: "Door repair", payment_plan: "It depends", payment_arrangements: "Two payments",
      monthly_rent: "900", approver: "Hidden approver", possible_money: "Hidden note"
    )

    assert_difference("LandlordIntakeQuestion.count", 1) do
      post landlord_intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { landlord_intake_question: { survey_answers: answers } }
    end

    assert_redirected_to messages_path
    saved = @conversation.reload.landlord_intake_question.survey_answers
    assert_equal "It depends", saved["payment_plan"]
    assert_equal "1", saved["amount_discussed_unsure"]
    assert_equal "Replacement keys", saved["other_payment"]
    %w[amount_discussed monthly_rent approver possible_money].each { |key| assert_not saved.key?(key) }
  end

  test "validates visible rent questions and keeps submitted answers on rerender" do
    log_in_as(@landlord)
    answers = UPDATED_ANSWERS.merge(
      signing_authority: "I need someone else’s approval", approver: "Jo, property owner",
      money: "Yes", payment_categories: [ "Rent" ], amount_discussed: "-100", payment_plan: "Yes"
    )

    assert_no_difference("LandlordIntakeQuestion.count") do
      post landlord_intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { landlord_intake_question: { survey_answers: answers } }
    end

    assert_response :unprocessable_entity
    assert_select "#survey_amount_discussed_error", /non-negative/
    assert_select "#survey_monthly_rent:not([hidden]) #survey_monthly_rent_error", count: 0
    assert_select "#survey_approver:not([hidden]) textarea", text: "Jo, property owner"
    assert_select "#survey_possible_money[hidden][disabled]"
  end

  test "submits an uncertain money dispute with an optional note and no financial answers" do
    log_in_as(@landlord)
    answers = UPDATED_ANSWERS.merge(
      money: IntakeSurvey::UNSURE, possible_money: "I need to check the account",
      payment_categories: [ "Rent" ], amount_discussed: "-100"
    )
    post landlord_intake_questions_path(conversation_id: @conversation.ConversationID),
      params: { landlord_intake_question: { survey_answers: answers } }

    assert_redirected_to messages_path
    saved = @conversation.reload.landlord_intake_question.survey_answers
    assert_equal "I need to check the account", saved["possible_money"]
    assert_not saved.key?("payment_categories")
    assert_not saved.key?("amount_discussed")
  end

  test "redirects to login when not authenticated" do
    get new_landlord_intake_question_path
    assert_redirected_to login_path
  end

  test "redirects non-landlord users" do
    log_in_as(@tenant)
    get new_landlord_intake_question_path
    assert_redirected_to messages_path
  end

  test "renders new intake form for logged-in landlord" do
    log_in_as(@landlord)
    get new_landlord_intake_question_path
    assert_response :success
  end

  test "shows the unsure issue choice when the tenant requested the negotiation" do
    @conversation.update!(requested_by: "Tenant")
    log_in_as(@landlord)

    get new_landlord_intake_question_path(conversation_id: @conversation.ConversationID)
    assert_response :success
    assert_select "#reason_i_m_not_sure"
  end

  test "shows the unsure issue choice even when the landlord requested the negotiation" do
    @conversation.update!(requested_by: "Landlord")
    log_in_as(@landlord)

    get new_landlord_intake_question_path(conversation_id: @conversation.ConversationID)
    assert_response :success
    assert_select "#reason_i_m_not_sure"
  end

  test "links an intake with optional fields left blank to the existing case" do
    log_in_as(@landlord)
    answers = { issues: [ "Property damage" ], money: "Yes", payment_categories: [ "Rent" ] }

    assert_difference("LandlordIntakeQuestion.count", 1) do
      post landlord_intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { landlord_intake_question: { survey_answers: answers } }
    end

    assert_redirected_to messages_path
    assert_equal answers.stringify_keys, @conversation.reload.landlord_intake_question.survey_answers
  end

  test "shows the updated form for a legacy case submission and preserves the case" do
    log_in_as(@landlord)
    url = landlord_intake_questions_path(conversation_id: @conversation.ConversationID)

    assert_no_difference("LandlordIntakeQuestion.count") do
      post url, params: { landlord_intake_question: VALID_INTAKE_PARAMS }
    end

    assert_response :unprocessable_entity
    assert_select "form[action=?]", url
    assert_select "[role=alert]", /intake questions have been updated/

    post url, params: { landlord_intake_question: { survey_answers: UPDATED_ANSWERS } }
    assert_redirected_to messages_path
    assert_equal UPDATED_ANSWERS.stringify_keys, @conversation.reload.landlord_intake_question.survey_answers
  end

  test "requires the answers that determine survey branching" do
    log_in_as(@landlord)

    assert_no_difference("LandlordIntakeQuestion.count") do
      post landlord_intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { landlord_intake_question: { survey_answers: { narrative: "A dispute" } } }
    end

    assert_response :unprocessable_entity
    assert_select "#survey_issues_error", /required/i
    assert_select "#survey_money_error", /required/i
  end

  test "requires a payment category only when money is involved" do
    log_in_as(@landlord)

    assert_no_difference("LandlordIntakeQuestion.count") do
      post landlord_intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { landlord_intake_question: { survey_answers: UPDATED_ANSWERS.merge(money: "Yes") } }
    end

    assert_response :unprocessable_entity
    assert_select "#survey_payment_categories_error", /required/i
  end

  test "visiting intake without a pending request or existing mediation redirects" do
    @conversation.update!(deleted_at: Time.current)
    log_in_as(@landlord)

    get new_landlord_intake_question_path
    assert_redirected_to messages_path
    assert_equal "We couldn't find a negotiation awaiting your intake.", flash[:alert]
  end

  test "submitting intake without a matching mediation does not silently succeed" do
    @conversation.update!(deleted_at: Time.current)
    log_in_as(@landlord)

    assert_no_difference("LandlordIntakeQuestion.count") do
      post landlord_intake_questions_path, params: { landlord_intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    assert_redirected_to messages_path
    assert_equal "We couldn't find a negotiation awaiting your intake.", flash[:alert]
  end

  # --- Pre-request intake (requester completes intake before the request exists) ---

  test "completing intake before a request creates the mediation with intake attached" do
    tenant2 = users(:tenant2)
    log_in_as(@landlord)

    post mediations_path, params: { tenant_email: tenant2.Email }
    assert_redirected_to new_landlord_intake_question_path

    get new_landlord_intake_question_path
    assert_response :success
    assert_select "#reason_i_m_not_sure"

    assert_no_difference [ "LandlordIntakeQuestion.count", "PrimaryMessageGroup.count" ] do
      post landlord_intake_questions_path, params: { landlord_intake_question: VALID_INTAKE_PARAMS }
    end
    assert_response :unprocessable_entity
    assert_not_nil session[:pending_mediation_request]

    assert_difference [ "LandlordIntakeQuestion.count", "PrimaryMessageGroup.count" ], 1 do
      post landlord_intake_questions_path, params: { landlord_intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    mediation = PrimaryMessageGroup.order(:ConversationID).last
    intake = LandlordIntakeQuestion.order(:LandlordIntakeID).last

    assert_equal UPDATED_ANSWERS.stringify_keys, intake.survey_answers
    assert_equal intake.LandlordIntakeID, mediation.LandlordIntakeID
    assert_equal tenant2.UserID, mediation.TenantID
    assert_equal @landlord.UserID, mediation.LandlordID
    assert_equal "Landlord", mediation.requested_by
    assert_redirected_to messages_path
    assert_equal "Negotiation request sent to #{tenant2.Email}. If they have an account, they can accept your request. Otherwise, they'll be invited to join the site.", flash[:notice]
    assert_nil session[:pending_mediation_request]
  end

  test "sends the tenant a notification email when completing pre-request intake and their preference is on" do
    tenant2 = users(:tenant2)
    tenant2.update!(notify_new_mediation_request: true)
    log_in_as(@landlord)

    post mediations_path, params: { tenant_email: tenant2.Email }

    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs do
      post landlord_intake_questions_path, params: { landlord_intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    tenant_emails = ActionMailer::Base.deliveries.select { |m| m.to.include?(tenant2.Email) }
    assert_not_empty tenant_emails
    assert_equal "mediation_request", tenant2.notifications.sole.event
  end

  test "does not email the tenant when completing pre-request intake and their preference is off" do
    tenant2 = users(:tenant2)
    tenant2.update!(notify_new_mediation_request: false)
    log_in_as(@landlord)

    post mediations_path, params: { tenant_email: tenant2.Email }

    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs do
      post landlord_intake_questions_path, params: { landlord_intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    tenant_emails = ActionMailer::Base.deliveries.select { |m| m.to.include?(tenant2.Email) }
    assert_empty tenant_emails
    assert_equal "mediation_request", tenant2.notifications.sole.event
  end

  test "target becoming ineligible between the email step and intake submission rolls back cleanly" do
    tenant2 = users(:tenant2)
    log_in_as(@landlord)

    post mediations_path, params: { tenant_email: tenant2.Email }
    tenant2.update!(Email: "changed_tenant@email.com")

    assert_no_difference [ "LandlordIntakeQuestion.count", "PrimaryMessageGroup.count" ] do
      post landlord_intake_questions_path, params: { landlord_intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    assert_redirected_to new_mediation_path
    assert_equal "No tenant account found with that email.", flash[:alert]
    assert_nil session[:pending_mediation_request]
  end
end
