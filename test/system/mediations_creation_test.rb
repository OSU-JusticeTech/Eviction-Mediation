require "application_system_test_case"

class MediationsCreationTest < ApplicationSystemTestCase
  setup do
    @tenant = users(:tenant1)
    @landlord = users(:landlord1)
    @admin = users(:admin1)
  end

  test "new mediation page requires authentication" do
    visit new_mediation_path

    assert_current_path login_path
    assert_text "You must be logged in to access the mediations."
  end

  test "tenant can view new mediation form" do
    sign_in_as(@tenant)
    visit new_mediation_path
    dismiss_terms_modal_if_present

    assert_selector "h1", text: "Request New Negotiation"
    assert_text "Landlord's Email:"
    assert_selector "input#landlord_email"
    assert_button "Request Negotiation"
  end

  test "landlord can view new mediation form" do
    sign_in_as(@landlord)
    visit new_mediation_path
    dismiss_terms_modal_if_present

    assert_selector "h1", text: "Request New Negotiation"
    assert_text "Enter the tenant's email address"
    assert_selector "input#tenant-email"
    assert_button "Request Negotiation"
  end

  test "landlord must complete intake before a request is sent to an existing tenant" do
    sign_in_as(@landlord)
    visit new_mediation_path
    dismiss_terms_modal_if_present

    fill_in "tenant-email", with: @tenant.Email
    click_button "Request Negotiation"

    assert_current_path new_landlord_intake_question_path
    assert_selector "h1", text: "Tell Us About Your Dispute"

    fill_in_landlord_intake

    assert_current_path messages_path
    assert_text "Negotiation request sent to #{@tenant.Email}"
  end

  test "tenant must complete intake before a request is sent to an existing landlord" do
    sign_in_as(@tenant)
    visit new_mediation_path
    dismiss_terms_modal_if_present

    fill_in "landlord_email", with: @landlord.Email
    click_button "Request Negotiation"

    assert_current_path new_intake_question_path
    assert_selector "h1", text: "Tell Us About Your Dispute"

    fill_in_tenant_intake

    assert_current_path messages_path
    assert_selector ".flash-notice", text: "Negotiation requested with #{@landlord.CompanyName}"
  end

  test "tenant requesting an unregistered landlord email sends an invitation without going through intake" do
    sign_in_as(@tenant)
    visit new_mediation_path
    dismiss_terms_modal_if_present

    ActionMailer::Base.deliveries.clear

    fill_in "landlord_email", with: "not_registered@example.com"
    click_button "Request Negotiation"

    assert_current_path messages_path
    assert_selector ".flash-notice", text: "Invitation email sent to not_registered@example.com"

    invite_emails = ActionMailer::Base.deliveries.select { |m| m.to.include?("not_registered@example.com") }
    assert_equal 1, invite_emails.size
    assert_match(/invited to join/i, invite_emails.first.subject)
  end

  private

  def check_reason(reason_id)
    find(".reason-multiselect__toggle").click
    check reason_id
  end

  def fill_in_tenant_intake
    assert_button "Submit", disabled: false
    assert_no_selector '[data-intake-survey-target="status"]'
    assert_no_selector "#survey_monthly_rent"
    choose "survey_money_no"
    click_button "Submit"
    assert_current_path new_intake_question_path
    assert_selector ".reason-multiselect[open]"
    find(".reason-multiselect__toggle").click
    find(".reason-multiselect__toggle").send_keys(:enter)
    assert_field "reason_past_due_rent_or_an_upcoming_late_payment"
    assert_selector ".reason-scroll-hint", visible: :all do |hint|
      hint.style("opacity").fetch("opacity").to_f > 0
    end
    find("#reason_past_due_rent_or_an_upcoming_late_payment").send_keys(:escape)
    assert_no_selector ".reason-multiselect[open]"
    check_reason "reason_past_due_rent_or_an_upcoming_late_payment"
    fill_in "survey_narrative_value", with: "Lost job hours and fell behind on rent."
    check "survey_outcomes_stay_in_my_home"
    check "survey_outcomes_something_else"
    assert_selector ".intake-question-card #survey_outcomes + #survey_other_outcome"
    fill_in "survey_other_outcome_value", with: "Correct the rent ledger"

    choose "survey_money_yes"
    choose "survey_disagreement_yes"
    choose "survey_escrow_yes"
    assert_visible_intake_questions %w[issues narrative outcomes other_outcome money housing_assistance
      monthly_rent regular_rent_due past_due_rent rental_periods disagreement disagreement_details
      escrow escrow_details payment_amount]
    assert_intake_cards_contain_labels
    original_size = page.current_window.size
    begin
      page.current_window.resize_to(390, 844)
      assert_operator page.evaluate_script("window.innerWidth"), :<=, 480
      assert_intake_cards_contain_labels
    ensure
      page.current_window.resize_to(*original_size)
    end

    find(".reason-multiselect__toggle").click
    uncheck "reason_past_due_rent_or_an_upcoming_late_payment"
    assert_no_selector "#survey_monthly_rent"
    assert_selector "#survey_payment_amount"
    check "reason_disagreement_about_rent_fees_or_payments"
    assert_selector "#survey_monthly_rent"
    choose "survey_disagreement_no"
    choose "survey_escrow_i_m_not_sure"
    assert_no_selector "#survey_disagreement_details"
    assert_no_selector "#survey_escrow_details"

    choose "survey_money_i_m_not_sure"
    assert_selector "#survey_possible_money"
    assert_no_selector "#survey_monthly_rent"
    assert_no_selector "#survey_payment_amount"
    choose "survey_money_no"
    assert_no_selector "#survey_possible_money"
    assert_visible_intake_questions %w[issues narrative outcomes other_outcome money]
    click_button "Submit"
  end

  def fill_in_landlord_intake
    check_reason "reason_property_damage"
    fill_in "survey_narrative_value", with: "The door needs repair."
    check "survey_outcomes_receive_payment"

    assert_no_selector "#survey_approver"
    choose "survey_signing_authority_i_m_not_sure"
    assert_selector "#survey_approver"
    choose "survey_signing_authority_i_need_someone_else_s_approval"
    fill_in "survey_approver_value", with: "Jo, property owner"

    choose "survey_money_yes"
    assert_selector "#survey_amount_discussed"
    assert_no_selector "#survey_monthly_rent"
    click_button "Submit"
    assert_current_path new_landlord_intake_question_path
    check "survey_payment_categories_rent"
    check "survey_payment_categories_other"
    assert_selector ".intake-question-card #survey_payment_categories + #survey_other_payment"
    uncheck "survey_payment_categories_other"
    choose "survey_disagreement_yes"
    choose "survey_escrow_yes"
    assert_visible_intake_questions %w[issues narrative outcomes signing_authority approver money payment_categories
      amount_discussed amount_details housing_assistance monthly_rent regular_rent_due past_due_rent rental_periods
      disagreement disagreement_details escrow escrow_details payment_plan payment_arrangements]
    assert_intake_cards_contain_labels
    check "survey_monthly_rent_unsure"
    assert_field "survey_monthly_rent_value", disabled: true

    uncheck "survey_payment_categories_rent"
    assert_no_selector "#survey_monthly_rent"
    assert_no_selector "#survey_escrow_details"
    choose "survey_money_i_m_not_sure"
    assert_selector "#survey_possible_money"
    assert_no_selector "#survey_payment_plan"
    choose "survey_money_no"
    assert_no_selector "#survey_possible_money"
    assert_no_selector "#survey_payment_categories"
    choose "survey_money_yes"
    check "survey_payment_categories_repair_costs_or_property_damage"
    fill_in "survey_amount_discussed_value", with: "100"
    choose "survey_payment_plan_it_depends"
    click_button "Submit"
  end

  def assert_visible_intake_questions(keys)
    assert_equal keys, all("fieldset.intake-question").map { |question| question["data-key"] }
  end

  def assert_intake_cards_contain_labels
    outside = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll(".intake-question-label"))
        .filter(label => label.getClientRects().length)
        .filter(label => {
          const title = label.getBoundingClientRect()
          const card = label.closest(".intake-question-card").getBoundingClientRect()
          return title.top <= card.top || title.bottom >= card.bottom ||
            title.left < card.left || title.right > card.right ||
            card.left < 0 || card.right > document.documentElement.clientWidth
        })
        .map(label => label.id)
    JS
    assert_empty outside
  end

  def sign_in_as(user)
    visit login_path
    fill_in "email", with: user.Email
    fill_in "password", with: "password"
    click_button "Log In"
    dismiss_terms_modal_if_present
  end

  def dismiss_terms_modal_if_present
    accept_terms_if_present
  end
end
