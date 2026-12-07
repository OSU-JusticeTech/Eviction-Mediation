require "test_helper"

class MessagesControllerTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper
  def setup
    @tenant = users(:tenant1) # Assume a fixture for a tenant user
    @landlord = users(:landlord1) # Assume a fixture for a landlord user
    @mediation = primary_message_groups(:one) # Assume a fixture for mediation
  end

  def log_in_as(user, expect_success: true)
    post login_path, params: { email: user[:Email], password: "password" }
    assert_redirected_to dashboard_url
    follow_redirect!
    assert_response(:success) if expect_success
  end

  test "should redirect to login if not logged in" do
    get messages_path
    assert_redirected_to login_path
    assert_equal "You must be logged in to access the dashboard.", flash[:alert]
  end

  test "tenant should see tenant_index if mediation exists" do
    log_in_as(@tenant)
    get messages_path
    assert_response :success
    assert_select "h1", "Tenant Negotiation & Messages"
  end

  test "tenant with no mediations sees the empty state" do
    tenant_without_mediations = users(:tenant3)
    log_in_as(tenant_without_mediations)
    get messages_path
    assert_response :success
    assert_select "p.mediation-status", text: /No negotiations exist/i
  end

  test "landlord should see landlord_index if mediation exists" do
    log_in_as(@landlord)
    get messages_path
    assert_response :success
    assert_select "h1", "Landlord Negotiation & Messages"
  end

  test "unauthorized users should get forbidden response" do
    unauthorized_user = users(:random1)
    log_in_as(unauthorized_user, expect_success: false)
    get messages_path
    assert_response :forbidden
    assert_match "Access Denied", response.body
  end

  test "should get summary for ended mediation" do
    @mediation.update!(deleted_at: Time.current)
    log_in_as(@tenant)
    get mediation_summary_path(@mediation.ConversationID)
    assert_response :success
    assert_select "h1", "Mediation Summary"
  end

  test "ended case summary preserves shared intake details and limits new sensitive answers" do
    activate_mediation(@mediation)
    @mediation.intake_question.update!(survey_answers: {
      "issues" => [ "Past-due rent or an upcoming late payment" ],
      "narrative" => "The heater stopped working",
      "outcomes" => [ "Stay in my home" ],
      "money" => "Yes",
      "monthly_rent" => "825",
      "escrow" => "Yes",
      "escrow_details" => "Private escrow reference",
      "payment_amount" => "0",
      "payment_amount_date" => "2026-12-12"
    })
    @mediation.update!(deleted_at: Time.current)

    log_in_as(@landlord)
    get mediation_summary_path(@mediation.ConversationID)

    assert_response :success
    assert_select ".info-row .value", text: "The heater stopped working"
    assert_select ".info-row .value", text: "$825.00"
    assert_select ".info-row .value", text: "Receive Payment"
    assert_not_includes response.body, "Private escrow reference"
    assert_not_includes response.body, "2026-12-12"
    assert_select ".info-row .label", text: "Receives Section 8", count: 0

    @mediation.landlord_intake_question.update!(survey_answers: {
      "issues" => [ "Property damage" ],
      "narrative" => "The door needs repair",
      "money" => "No",
      "signing_authority" => "I need someone else’s approval",
      "approver" => "Private approver name"
    })

    log_in_as(@tenant)
    get mediation_summary_path(@mediation.ConversationID)
    assert_response :success
    assert_select ".info-row .value", text: "The door needs repair"
    assert_not_includes response.body, "Private approver name"

    [users(:mediator1), users(:admin1)].each do |user|
      log_in_as(user)
      get mediation_summary_path(@mediation.ConversationID)
      assert_response :success
      assert_select ".info-row .value", text: "Private escrow reference"
      assert_select ".info-row .value", text: "$0.00 · 2026-12-12"
      assert_select ".info-row .value", text: "Private approver name"
    end

    log_in_as(users(:mediator2))
    get mediation_summary_path(@mediation.ConversationID)
    assert_response :forbidden
  end

  test "should redirect active mediation summary" do
    log_in_as(@tenant)
    get mediation_summary_path(@mediation.ConversationID)
    assert_redirected_to messages_path
  end

  test "summary signed document links use authorized record routes for both storage types" do
    @mediation.update!(deleted_at: Time.current)
    message = Message.create!(ConversationID: @mediation.ConversationID, SenderID: @tenant.UserID,
      MessageDate: Time.current, Contents: "Signed documents")
    files = ["userFiles/historical.html", "privateDocuments/current.html"].map do |locator|
      file = FileDraft.create!(CreatorID: @tenant.UserID, FileName: "Signed agreement", FileTypes: "html",
        FileURLPath: locator, TenantSignature: true, LandlordSignature: true)
      FileAttachment.create!(FileID: file.FileID, MessageID: message.MessageID)
      file
    end
    log_in_as(@tenant)
    get mediation_summary_path(@mediation.ConversationID)
    assert_response :success
    files.each do |file|
      assert_select "a[href=?]", view_file_path(file.FileID), text: "Signed agreement"
      assert_not_includes response.body, file.FileURLPath
    end
    assert_select "a[href^='/userFiles/']", count: 0
    assert_select "a[href^='/privateDocuments/']", count: 0
  end

  test "mediator is redirected from index" do
    mediator = users(:mediator1)
    log_in_as(mediator)

    get messages_path

    assert_redirected_to third_party_mediations_path
  end

  test "show returns not found when conversation does not exist" do
    log_in_as(@tenant)

    get message_path(999_999)

    assert_response :not_found
    assert_match "Conversation not found", response.body
  end

  test "show forbids users outside the conversation" do
    outsider = users(:tenant2)
    log_in_as(outsider)

    get message_path(@mediation.ConversationID)

    assert_response :forbidden
    assert_match "Access Denied", response.body
  end

  test "request mediator succeeds when not yet requested" do
    @mediation.update!(MediatorRequested: false, MediatorAssigned: false)
    log_in_as(@tenant)

    patch request_mediator_message_path(@mediation)

    assert_redirected_to messages_path
    assert_equal true, @mediation.reload.MediatorRequested
  end

  test "request mediator does not duplicate request" do
    @mediation.update!(MediatorRequested: true, MediatorAssigned: true)
    log_in_as(@tenant)

    patch request_mediator_message_path(@mediation)

    assert_redirected_to messages_path
    assert_equal "Mediator already requested or assigned.", flash[:alert]
  end

  test "create returns duplicate accepted for repeated json message" do
    log_in_as(@tenant)
    Message.create!(
      ConversationID: @mediation.ConversationID,
      SenderID: @tenant.UserID,
      recipientID: @landlord.UserID,
      MessageDate: Time.current,
      Contents: "dupe-content"
    )

    post messages_path,
      params: { ConversationID: @mediation.ConversationID, Contents: "dupe-content" },
      as: :json

    assert_response :accepted
  end

  test "create returns not found for missing conversation" do
    log_in_as(@tenant)
    orphan_string = MessageString.create!(Role: "Primary")

    post messages_path,
      params: { ConversationID: orphan_string.ConversationID, Contents: "hello" },
      as: :json

    assert_response :not_found
  end

  test "show includes Zoom link for upcoming scheduled meeting" do
    activate_mediation(@mediation)
    MediatorScheduledMeeting.insert!({
      MediatorID: users(:mediator1).UserID,
      ConversationID: @mediation.ConversationID,
      StartTime: 1.day.from_now,
      EndTime: 1.day.from_now + 30.minutes,
      Status: "scheduled",
      ZoomLink: "https://us02web.zoom.us/j/123456789"
    })
    log_in_as(@tenant)

    get message_path(@mediation.ConversationID)

    assert_response :success
    assert_select "[data-upcoming-meeting] a[href=?]", "https://us02web.zoom.us/j/123456789"
  end

  test "show renders conversation for tenant participant" do
    activate_mediation(@mediation)
    log_in_as(@tenant)

    get message_path(@mediation.ConversationID)

    assert_response :success
  end

  test "show redirects to ended prompt for deleted mediation" do
    @mediation.update!(deleted_at: Time.current)
    log_in_as(@tenant)

    get message_path(@mediation.ConversationID)

    assert_redirected_to mediation_ended_prompt_path(@mediation.ConversationID)
  end

  test "show denies mediator not assigned to conversation" do
    @mediation.update!(MediatorID: users(:mediator2).UserID)
    log_in_as(users(:mediator1))

    get message_path(@mediation.ConversationID)

    assert_response :forbidden
  end

  test "create json denies outsider" do
    outsider = users(:tenant2)
    log_in_as(outsider)

    post messages_path,
      params: { ConversationID: @mediation.ConversationID, Contents: "blocked" },
      as: :json

    assert_response :forbidden
  end

  test "create html redirects to conversation on success" do
    log_in_as(@tenant)

    assert_difference("Message.count", 1) do
      post messages_path, params: { ConversationID: @mediation.ConversationID, Contents: "hello html" }
    end

    assert_redirected_to message_path(@mediation.ConversationID)
  end

  test "request mediator redirects to ended prompt when mediation deleted" do
    @mediation.update!(deleted_at: Time.current)
    log_in_as(@tenant)

    patch request_mediator_message_path(@mediation)

    assert_redirected_to mediation_ended_prompt_path(@mediation.ConversationID)
  end

  test "ended mediation summary denies outsider" do
    @mediation.update!(deleted_at: Time.current)
    outsider = users(:tenant2)
    log_in_as(outsider)

    get mediation_summary_path(@mediation.ConversationID)

    assert_response :forbidden
  end

  test "landlord index shows ended mediation in the past group" do
    @mediation.update!(deleted_at: Time.current)
    log_in_as(@landlord)

    get messages_path

    assert_response :success
    assert_select ".status-badge--past"
  end

  test "landlord index shows accept controls for a request awaiting the landlord" do
    @mediation.update!(accepted_by_landlord: false, accepted_by_tenant: false, deleted_at: nil)
    log_in_as(@landlord)

    get messages_path

    assert_response :success
    assert_select ".status-badge--pending"
    assert_select "form[action=?]", accept_mediation_path(@mediation)
  end

  test "landlord index renders an active mediation card with a view link" do
    activate_mediation(@mediation)
    log_in_as(@landlord)

    get messages_path

    assert_response :success
    assert_select ".status-badge--active"
    assert_select "a", text: "Open Messages"
  end

  test "landlord index shows intake button when tenant done but landlord intake missing" do
    intake = IntakeQuestion.create!(
      UserID: @tenant.UserID, Reason: "Failure to Pay Rent", BestOption: "Pay Missed Rent",
      Section8: false, MoneyOwed: 100, TotalCostOrMonthly: true, PayableToday: 50
    )
    @mediation.update!(accepted_by_landlord: true, accepted_by_tenant: true, IntakeID: intake.IntakeID, LandlordIntakeID: nil, deleted_at: nil)
    log_in_as(@landlord)

    get messages_path

    assert_response :success
    assert_select "a[href=?]", new_landlord_intake_question_path(conversation_id: @mediation.ConversationID), text: "Complete Intake Questions"
  end

  test "tenant index shows intake button when both intakes outstanding" do
    @mediation.update!(accepted_by_landlord: true, accepted_by_tenant: true, IntakeID: nil, LandlordIntakeID: nil, deleted_at: nil)
    log_in_as(@tenant)

    get messages_path

    assert_response :success
    assert_select "a[href=?]", new_intake_question_path(conversation_id: @mediation.ConversationID), text: "Complete Intake Questions"
  end

  test "tenant index renders an active mediation card with an access link" do
    activate_mediation(@mediation)
    log_in_as(@tenant)

    get messages_path

    assert_response :success
    assert_select ".status-badge--active"
    assert_select "a", text: "Open Messages"
  end


  # Security Fix 3B: viewing a document does not authorize attaching it.
  test "Security Fix 3B rejects foreign attachment without side effects" do
    log_in_as(@tenant)
    file = FileDraft.create!(CreatorID: @tenant.UserID, FileName: "Security attachment",
      FileTypes: "html", FileURLPath: "security-attachment.html")
    file.update!(CreatorID: @landlord.UserID)
    assert_nil FileDraft.find_viewable_by(@tenant, file.FileID)
    assert_no_difference(["Message.count", "FileAttachment.count"]) do
      assert_no_broadcasts("messages_#{@mediation.ConversationID}") do
        post messages_path, params: { ConversationID: @mediation.ConversationID, Contents: "Rejected attachment",
          file_id: file.FileID }, as: :json
      end
    end
    assert_response :unprocessable_entity
    assert_nil FileDraft.find_viewable_by(@tenant, file.FileID)
  end

  test "Security Fix 3B rejects foreign viewable attachment without side effects" do
    log_in_as(@tenant)
    file = FileDraft.create!(CreatorID: @tenant.UserID, FileName: "Security attachment",
      FileTypes: "html", FileURLPath: "security-attachment.html")
    file.update!(CreatorID: @landlord.UserID)
    message = Message.create!(ConversationID: @mediation.ConversationID,
      SenderID: @tenant.UserID, Contents: "Already visible", MessageDate: 1.minute.ago)
    FileAttachment.create!(MessageID: message.MessageID, FileID: file.FileID)
    assert_equal file, FileDraft.find_viewable_by(@tenant, file.FileID)
    assert_no_difference(["Message.count", "FileAttachment.count"]) do
      assert_no_broadcasts("messages_#{@mediation.ConversationID}") do
        post messages_path, params: { ConversationID: @mediation.ConversationID, Contents: "Rejected attachment",
          file_id: file.FileID }, as: :json
      end
    end
    assert_response :unprocessable_entity
  end

  test "Security Fix 3B rejects deleted attachment without side effects" do
    log_in_as(@tenant)
    file = FileDraft.create!(CreatorID: @tenant.UserID, FileName: "Security attachment",
      FileTypes: "html", FileURLPath: "security-attachment.html")
    file.update!(UserDeletedAt: Time.current)
    assert_no_difference(["Message.count", "FileAttachment.count"]) do
      assert_no_broadcasts("messages_#{@mediation.ConversationID}") do
        post messages_path, params: { ConversationID: @mediation.ConversationID, Contents: "Rejected attachment",
          file_id: file.FileID }, as: :json
      end
    end
    assert_response :unprocessable_entity
  end

  test "Security Fix 3B rejects missing attachment without side effects" do
    log_in_as(@tenant)
    file = FileDraft.create!(CreatorID: @tenant.UserID, FileName: "Security attachment",
      FileTypes: "html", FileURLPath: "security-attachment.html")
    assert_no_difference(["Message.count", "FileAttachment.count"]) do
      assert_no_broadcasts("messages_#{@mediation.ConversationID}") do
        post messages_path, params: { ConversationID: @mediation.ConversationID, Contents: "Rejected attachment",
          file_id: "does-not-exist" }, as: :json
      end
    end
    assert_response :unprocessable_entity
  end

  test "Security Fix 3B rejects foreign agreement attachment without side effects" do
    log_in_as(@tenant)
    file = FileDraft.create!(CreatorID: @tenant.UserID, FileName: "Security attachment",
      FileTypes: "html", FileURLPath: "security-attachment.html")
    file.update!(CreatorID: @landlord.UserID)
    file.update!(AgreementTemplate: "a", AgreementVersion: 1)
    assert_no_difference(["Message.count", "FileAttachment.count"]) do
      assert_no_broadcasts("messages_#{@mediation.ConversationID}") do
        post messages_path, params: { ConversationID: @mediation.ConversationID, Contents: "Rejected attachment",
          file_id: file.FileID }, as: :json
      end
    end
    assert_response :unprocessable_entity
  end

  test "Security Fix 3B rejects different conversation agreement attachment without side effects" do
    log_in_as(@tenant)
    file = FileDraft.create!(CreatorID: @tenant.UserID, FileName: "Security attachment",
      FileTypes: "html", FileURLPath: "security-attachment.html")
    file.update!(AgreementTemplate: "a", AgreementVersion: 1)
    file.update!(AgreementConversationID: primary_message_groups(:two).ConversationID)
    assert_no_difference(["Message.count", "FileAttachment.count"]) do
      assert_no_broadcasts("messages_#{@mediation.ConversationID}") do
        post messages_path, params: { ConversationID: @mediation.ConversationID, Contents: "Rejected attachment",
          file_id: file.FileID }, as: :json
      end
    end
    assert_response :unprocessable_entity
  end

  [nil, "unbound", "same conversation"].each do |agreement|
    test "Security Fix 3B accepts owned #{agreement || 'ordinary'} attachment" do
      log_in_as(@tenant)
      file = FileDraft.create!(CreatorID: @tenant.UserID, FileName: "Owned attachment",
        FileTypes: "html", FileURLPath: "owned-attachment.html")
      if agreement
        file.update!(AgreementTemplate: "a", AgreementVersion: 1,
          AgreementConversationID: agreement == "same conversation" ? @mediation.ConversationID : nil)
      end
      assert_difference(["Message.count", "FileAttachment.count"], 1) do
        assert_broadcasts("messages_#{@mediation.ConversationID}", 1) do
          post messages_path, params: { ConversationID: @mediation.ConversationID,
            Contents: "Owned attachment", file_id: file.FileID }, as: :json
        end
      end
      assert_response :success
      assert FileAttachment.exists?(FileID: file.FileID, MessageID: Message.order(:MessageID).last.MessageID)
      assert_equal @mediation.ConversationID, file.reload.agreement_conversation_id if agreement
    end
  end

  private

  test "show renders read-only chat for admin without composer or actions" do
    log_in_as(users(:admin1))

    get message_path(@mediation.ConversationID)

    assert_response :success
    # Composer is disabled (no message form) for read-only admin access
    assert_select "[data-composer-enabled='false']"
    assert_select ".composer-disabled"
    # Admin-only banner replaces participant-facing copy
    assert_select "[aria-labelledby='conversation-info-title'] h3", text: "Administrator View"
    # No end-mediation / request-mediator actions are offered to admins
    assert_select ".conversation-cta--danger", count: 0
  end

  # Navigation guard: pending mediations block Tenant/Landlord from show

  test "show redirects tenant from pending mediation awaiting landlord acceptance" do
    @mediation.update!(accepted_by_landlord: false, accepted_by_tenant: false, IntakeID: nil, deleted_at: nil)
    log_in_as(@tenant)

    get message_path(@mediation.ConversationID)

    assert_redirected_to messages_path
    assert_match /landlord/, flash[:alert]
  end

  test "show redirects tenant from pending mediation awaiting tenant acceptance" do
    @mediation.update!(accepted_by_landlord: true, accepted_by_tenant: false, IntakeID: nil, deleted_at: nil)
    log_in_as(@tenant)

    get message_path(@mediation.ConversationID)

    assert_redirected_to messages_path
    assert_match /accept/, flash[:alert]
  end

  test "show redirects tenant from pending mediation awaiting their intake" do
    @mediation.update!(accepted_by_landlord: true, accepted_by_tenant: true, IntakeID: nil, LandlordIntakeID: nil, deleted_at: nil)
    log_in_as(@tenant)

    get message_path(@mediation.ConversationID)

    assert_redirected_to messages_path
    assert_match /intake/, flash[:alert]
  end

  test "show gives tenant a waiting message when landlord intake is outstanding" do
    intake = IntakeQuestion.create!(
      UserID: @tenant.UserID, Reason: "Failure to Pay Rent", BestOption: "Pay Missed Rent",
      Section8: false, MoneyOwed: 100, TotalCostOrMonthly: true, PayableToday: 50
    )
    @mediation.update!(accepted_by_landlord: true, accepted_by_tenant: true, IntakeID: intake.IntakeID, LandlordIntakeID: nil, deleted_at: nil)
    log_in_as(@tenant)

    get message_path(@mediation.ConversationID)

    assert_redirected_to messages_path
    assert_match /waiting/i, flash[:alert]
  end

  test "show redirects landlord when their intake is outstanding" do
    intake = IntakeQuestion.create!(
      UserID: @tenant.UserID, Reason: "Failure to Pay Rent", BestOption: "Pay Missed Rent",
      Section8: false, MoneyOwed: 100, TotalCostOrMonthly: true, PayableToday: 50
    )
    @mediation.update!(accepted_by_landlord: true, accepted_by_tenant: true, IntakeID: intake.IntakeID, LandlordIntakeID: nil, deleted_at: nil)
    log_in_as(@landlord)

    get message_path(@mediation.ConversationID)

    assert_redirected_to messages_path
    assert_match /intake/, flash[:alert]
  end

  test "show redirects landlord from pending mediation awaiting acceptance" do
    @mediation.update!(accepted_by_landlord: false, accepted_by_tenant: false, IntakeID: nil, LandlordIntakeID: nil, deleted_at: nil)
    log_in_as(@landlord)

    get message_path(@mediation.ConversationID)

    assert_redirected_to messages_path
    assert flash[:alert].present?
  end

  test "show allows admin to view pending mediation" do
    @mediation.update!(accepted_by_landlord: false, accepted_by_tenant: false, IntakeID: nil, deleted_at: nil)
    log_in_as(users(:admin1))

    get message_path(@mediation.ConversationID)

    assert_response :success
  end

  test "create denies admin posting a message" do
    log_in_as(users(:admin1))

    assert_no_difference("Message.count") do
      post messages_path,
        params: { ConversationID: @mediation.ConversationID, Contents: "admin should not post" },
        as: :json
    end

    assert_response :forbidden
  end
end
