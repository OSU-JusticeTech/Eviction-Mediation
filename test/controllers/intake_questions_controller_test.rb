require "test_helper"

class IntakeQuestionsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @tenant = users(:tenant1)
    @conversation = primary_message_groups(:one)
  end

  VALID_INTAKE_PARAMS = {
    Reason: [ "Failure to Pay Rent" ],
    DescribeCause: "Lost job hours",
    BestOption: "Pay Missed Rent",
    Section8: "false",
    MoneyOwed: 1000,
    TotalCostOrMonthly: "false",
    MonthlyRent: 900,
    DateDue: Date.today.to_s,
    PayableToday: 300
  }.freeze

  UPDATED_ANSWERS = {
    issues: [ "Repairs or unsafe living conditions" ],
    narrative: "The heater stopped working",
    outcomes: [ "Stay in my home", "Address repairs or living conditions" ],
    money: "No"
  }.freeze

  test "renders every tenant prompt in document order" do
    log_in_as(@tenant)
    get new_intake_question_path(conversation_id: @conversation.ConversationID)

    assert_select ".intake-question-card > fieldset" do |questions|
      assert_equal %w[issues narrative outcomes other_outcome money possible_money housing_assistance
        monthly_rent regular_rent_due past_due_rent rental_periods disagreement disagreement_details
        escrow escrow_details payment_amount], questions.map { |node| node["data-key"] }
      questions.each { |question| assert_select question, "h3.intake-question-label", count: 1 }
    end
    assert_select "#survey_housing_assistance a[href=?]", resources_path
    assert_select "#survey_outcomes + #survey_other_outcome[hidden][disabled]"
  end

  test "persists the complete tenant rent branch" do
    log_in_as(@tenant)
    answers = UPDATED_ANSWERS.merge(
      issues: [ "Past-due rent or an upcoming late payment" ], outcomes: [ "Something else" ],
      other_outcome: "Correct the ledger", money: "Yes", housing_assistance: "Yes",
      monthly_rent: "450.25", regular_rent_due: "The first", past_due_rent: "901",
      rental_periods: "October and November", disagreement: "Yes", disagreement_details: "Credit omitted",
      escrow: "Yes", escrow_details: "Case 123, $450 deposited",
      payment_amount: "0", payment_amount_date: "2026-12-12"
    )

    post intake_questions_path(conversation_id: @conversation.ConversationID),
      params: { intake_question: { survey_answers: answers } }

    assert_redirected_to messages_path
    assert_equal answers.stringify_keys, @conversation.reload.intake_question.survey_answers
  end

  test "rejects invalid tenant money choices and allows no without financial answers" do
    log_in_as(@tenant)
    url = intake_questions_path(conversation_id: @conversation.ConversationID)
    assert_no_difference("IntakeQuestion.count") do
      post url, params: { intake_question: { survey_answers: UPDATED_ANSWERS.merge(money: "Maybe") } }
    end
    assert_response :unprocessable_entity
    assert_select "#survey_money_error", /invalid selection/

    post url, params: { intake_question: { survey_answers: UPDATED_ANSWERS.merge(
      monthly_rent: "950", possible_money: "Inactive note", payment_amount: "-1"
    ) } }
    assert_redirected_to messages_path
    assert_equal UPDATED_ANSWERS.stringify_keys, @conversation.reload.intake_question.survey_answers
  end

  test "saves uncertain money answers and ignores amounts from inactive questions" do
    log_in_as(@tenant)
    answers = UPDATED_ANSWERS.merge(
      issues: [ "Disagreement about rent, fees, or payments" ], money: IntakeSurvey::UNSURE,
      possible_money: "The balance may include a fee", monthly_rent: "950", payment_amount: "50"
    )

    assert_difference("IntakeQuestion.count", 1) do
      post intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { intake_question: { survey_answers: answers } }
    end

    assert_redirected_to messages_path
    intake = @conversation.reload.intake_question
    assert_equal [ "Disagreement about rent, fees, or payments" ], intake.reasons
    assert_equal "The balance may include a fee", intake.survey_answers["possible_money"]
    assert_equal UPDATED_ANSWERS[:outcomes], intake.survey_answers["outcomes"]
    assert_not intake.survey_answers.key?("monthly_rent")
    assert_not intake.survey_answers.key?("payment_amount")
  end

  test "validates visible tenant rent questions and retains the active answers on rerender" do
    log_in_as(@tenant)
    answers = UPDATED_ANSWERS.merge(
      issues: [ "Past-due rent or an upcoming late payment" ], money: "Yes",
      monthly_rent: "-50", payment_amount_date: "2026-02-30"
    )

    assert_no_difference("IntakeQuestion.count") do
      post intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { intake_question: { survey_answers: answers } }
    end

    assert_response :unprocessable_entity
    assert_select "#survey_monthly_rent:not([hidden]) #survey_monthly_rent_error", /non-negative/
    assert_select "#survey_payment_amount_error", /valid date/
    assert_select "#survey_narrative_value", text: "The heater stopped working"
    assert_select "#survey_possible_money[hidden][disabled]"
  end

  test "saves a non-rent money dispute with a zero payment and date" do
    log_in_as(@tenant)
    answers = UPDATED_ANSWERS.merge(
      money: "Yes", payment_amount: "0", payment_amount_date: "2026-12-12", past_due_rent: "-10"
    )
    post intake_questions_path(conversation_id: @conversation.ConversationID),
      params: { intake_question: { survey_answers: answers } }

    assert_redirected_to messages_path
    saved = @conversation.reload.intake_question.survey_answers
    assert_equal "0", saved["payment_amount"]
    assert_equal "2026-12-12", saved["payment_amount_date"]
    assert_not saved.key?("past_due_rent")
  end

  test "redirects to login when not authenticated" do
    get new_intake_question_path(conversation_id: @conversation.ConversationID)
    assert_redirected_to login_path
  end

  test "renders new intake form for logged in tenant" do
    log_in_as(@tenant)

    get new_intake_question_path(conversation_id: @conversation.ConversationID)
    assert_response :success
    assert_select 'input[type=submit][disabled]'
    assert_select '[data-intake-survey-target="status"]', /reload the page/
  end

  test "shows the unsure issue choice when the landlord requested the negotiation" do
    @conversation.update!(requested_by: "Landlord")
    log_in_as(@tenant)

    get new_intake_question_path(conversation_id: @conversation.ConversationID)
    assert_response :success
    assert_select "#reason_i_m_not_sure"
  end

  test "shows the unsure issue choice even when the tenant requested the negotiation" do
    @conversation.update!(requested_by: "Tenant")
    log_in_as(@tenant)

    get new_intake_question_path(conversation_id: @conversation.ConversationID)
    assert_response :success
    assert_select "#reason_i_m_not_sure"
  end

  test "links an intake with optional fields left blank to the existing case" do
    log_in_as(@tenant)
    answers = { issues: [ "Past-due rent or an upcoming late payment" ], money: "Yes" }

    assert_difference("IntakeQuestion.count", 1) do
      post intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { intake_question: { survey_answers: answers } }
    end

    assert_redirected_to messages_path
    assert_equal answers.stringify_keys, @conversation.reload.intake_question.survey_answers
  end

  test "shows the updated form for a legacy case submission and preserves the case" do
    log_in_as(@tenant)
    url = intake_questions_path(conversation_id: @conversation.ConversationID)

    assert_no_difference("IntakeQuestion.count") do
      post url, params: { intake_question: VALID_INTAKE_PARAMS }
    end

    assert_response :unprocessable_entity
    assert_select "form[action=?]", url
    assert_select "[role=alert]", /intake questions have been updated/

    post url, params: { intake_question: { survey_answers: UPDATED_ANSWERS } }
    assert_redirected_to messages_path
    assert_equal UPDATED_ANSWERS.stringify_keys, @conversation.reload.intake_question.survey_answers
  end

  test "requires the answers that determine survey branching" do
    log_in_as(@tenant)

    assert_no_difference("IntakeQuestion.count") do
      post intake_questions_path(conversation_id: @conversation.ConversationID),
        params: { intake_question: { survey_answers: { narrative: "A dispute" } } }
    end

    assert_response :unprocessable_entity
    assert_select "#survey_issues_error", /required/i
    assert_select "#survey_money_error", /required/i
  end

  test "visiting intake without a pending request or existing mediation redirects" do
    @conversation.update!(deleted_at: Time.current)
    log_in_as(@tenant)

    get new_intake_question_path
    assert_redirected_to messages_path
    assert_equal "We couldn't find a negotiation awaiting your intake.", flash[:alert]
  end

  test "submitting intake without a matching mediation does not silently succeed" do
    @conversation.update!(deleted_at: Time.current)
    log_in_as(@tenant)

    assert_no_difference("IntakeQuestion.count") do
      post intake_questions_path, params: { intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    assert_redirected_to messages_path
    assert_equal "We couldn't find a negotiation awaiting your intake.", flash[:alert]
  end

  # --- Pre-request intake (requester completes intake before the request exists) ---

  test "completing intake before a request creates the mediation with intake attached" do
    landlord2 = users(:landlord2)
    log_in_as(@tenant)

    post mediations_path, params: { landlord_email: landlord2.Email }
    assert_redirected_to new_intake_question_path

    get new_intake_question_path
    assert_response :success
    assert_select "#reason_i_m_not_sure"

    assert_no_difference [ "IntakeQuestion.count", "PrimaryMessageGroup.count" ] do
      post intake_questions_path, params: { intake_question: VALID_INTAKE_PARAMS }
    end
    assert_response :unprocessable_entity
    assert_not_nil session[:pending_mediation_request]

    assert_difference [ "IntakeQuestion.count", "PrimaryMessageGroup.count" ], 1 do
      post intake_questions_path, params: { intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    mediation = PrimaryMessageGroup.order(:ConversationID).last
    intake = IntakeQuestion.order(:IntakeID).last

    assert_equal UPDATED_ANSWERS.stringify_keys, intake.survey_answers
    assert_equal intake.IntakeID, mediation.IntakeID
    assert_equal landlord2.UserID, mediation.LandlordID
    assert_equal @tenant.UserID, mediation.TenantID
    assert_equal "Tenant", mediation.requested_by
    assert_redirected_to messages_path
    assert_equal "Negotiation requested with #{landlord2.CompanyName || landlord2.Email}.", flash[:notice]
    assert_nil session[:pending_mediation_request]
  end

  test "sends the landlord a notification email when completing pre-request intake and their preference is on" do
    landlord2 = users(:landlord2)
    landlord2.update!(notify_new_mediation_request: true)
    log_in_as(@tenant)

    post mediations_path, params: { landlord_email: landlord2.Email }

    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs do
      post intake_questions_path, params: { intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    landlord_emails = ActionMailer::Base.deliveries.select { |m| m.to.include?(landlord2.Email) }
    assert_not_empty landlord_emails
    assert_equal "mediation_request", landlord2.notifications.sole.event
  end

  test "does not email the landlord when completing pre-request intake and their preference is off" do
    landlord2 = users(:landlord2)
    landlord2.update!(notify_new_mediation_request: false)
    log_in_as(@tenant)

    post mediations_path, params: { landlord_email: landlord2.Email }

    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs do
      post intake_questions_path, params: { intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    landlord_emails = ActionMailer::Base.deliveries.select { |m| m.to.include?(landlord2.Email) }
    assert_empty landlord_emails
    assert_equal "mediation_request", landlord2.notifications.sole.event
  end

  test "target becoming ineligible between the email step and intake submission rolls back cleanly" do
    landlord2 = users(:landlord2)
    log_in_as(@tenant)

    post mediations_path, params: { landlord_email: landlord2.Email }
    landlord2.update!(Email: "changed_address@email.com")

    assert_no_difference [ "IntakeQuestion.count", "PrimaryMessageGroup.count" ] do
      post intake_questions_path, params: { intake_question: { survey_answers: UPDATED_ANSWERS } }
    end

    assert_redirected_to new_mediation_path
    assert_equal "No landlord account found with that email.", flash[:alert]
    assert_nil session[:pending_mediation_request]
  end
end
