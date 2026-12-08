module UpdatedIntakeSurvey
  extend ActiveSupport::Concern

  included do
    serialize :survey_answers, coder: JSON

    before_validation :discard_inactive_answers, if: :updated_survey?
    validate :validate_survey_answers, if: :updated_survey?
  end

  def updated_survey?
    !survey_answers.nil?
  end

  def survey_questions
    self.class::SURVEY_QUESTIONS
  end

  private

  def discard_inactive_answers
    answers = {}
    survey_questions.each do |question|
      next unless question.visible?(answers)

      key = question.key.to_s
      if question.unsure && survey_answers[question.unsure_key] == "1"
        answers[question.unsure_key] = "1"
        next
      end

      value = survey_answers[key]
      value = value.map { |choice| choice.to_s.strip }.reject(&:blank?).uniq if value.is_a?(Array)
      value = value.to_s.strip unless value.is_a?(Array)
      answers[key] = value if value.present?
      next unless question.date_label

      date = survey_answers[question.date_key].to_s.strip
      answers[question.date_key] = date if date.present?
    end
    self.survey_answers = answers
    # The original tables require Reason. The full issue labels are stored as an
    # array because several of the updated choices contain commas.
    self[:Reason] = Array(answers["issues"]).join(", ")
  end

  def validate_survey_answers
    survey_questions.each do |question|
      next unless question.visible?(survey_answers)

      value = survey_answers[question.key.to_s]
      if question.required && value.blank? && survey_answers[question.unsure_key].blank?
        errors.add(question.key, "is required")
      elsif value.present? && question.options && (Array(value) - question.options).any?
        errors.add(question.key, "contains an invalid selection")
      elsif value.present? && question.kind == :money && !value.match?(/\A(?:\d+(?:\.\d{1,2})?|\.\d{1,2})\z/)
        errors.add(question.key, "must be a non-negative amount with up to two decimal places")
      end

      date = survey_answers[question.date_key]
      if date.present? && !valid_survey_date?(date)
        errors.add(question.date_key, "must be a valid date")
      end
    end
  end

  def valid_survey_date?(date)
    Date.iso8601(date).iso8601 == date
  rescue ArgumentError
    false
  end
end
