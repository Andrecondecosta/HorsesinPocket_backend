class UserMailer < ApplicationMailer
  default from: 'no-reply@horsesinpocket.com'

  # Confirmation email
  def confirmation_email(user)
    @user = user
    @confirmation_url = confirm_user_url(@user) # Generates the confirmation URL
    mail(to: @user.email, subject: "Email Confirmation - HorseHub")
  end

  # Password reset email
  def password_reset_email(user, token)
    @user = user
    @token = token
    mail(to: @user.email, subject: 'Reset Your Password')
  end
end
