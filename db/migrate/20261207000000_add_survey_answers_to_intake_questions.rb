class AddSurveyAnswersToIntakeQuestions < ActiveRecord::Migration[8.0]
  def change
    add_column :IntakeQuestions, :survey_answers, :text
    add_column :LandlordIntakeQuestions, :survey_answers, :text
  end
end
