import re
from datetime import datetime, time, timedelta

from django.core import mail
from django.core.cache import cache
from django.db import IntegrityError, transaction
from django.test import override_settings
from django.contrib.auth import get_user_model
from django.utils import timezone
from rest_framework.test import APITestCase
from unittest.mock import patch

from .models import (
    AuditEvent,
    DailyWater,
    EducationArticle,
    Food,
    FoodCategory,
    MealRecord,
)


User = get_user_model()


@override_settings(
    SECURE_SSL_REDIRECT=False,
    SESSION_COOKIE_SECURE=False,
    CSRF_COOKIE_SECURE=False,
    SECURE_HSTS_SECONDS=0,
)
class ApiWorkflowTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.user = User.objects.create_user(
            email="user@example.com",
            name="Test User",
            password="StrongPass123!",
        )
        self.admin = User.objects.create_superuser(
            email="nutrimate@admin.com",
            name="Test Admin",
            password="StrongPass123!",
        )
        self.category = FoodCategory.objects.create(name="Fruits")

    def test_protected_api_requires_authentication_in_development(self):
        dashboard = self.client.get("/api/v1/admin/dashboard/")
        self.assertEqual(dashboard.status_code, 401)
        meals = self.client.get("/api/v1/meals/")
        self.assertEqual(meals.status_code, 401)
        created = self.client.post(
            "/api/v1/meals/",
            {
                "name": "Oatmeal",
                "category": "Breakfast",
                "calories": 150,
                "protein": 5,
                "carbs": 27,
                "fat": 3,
            },
        )
        self.assertEqual(created.status_code, 401)

    @patch(
        "rest_framework.throttling.ScopedRateThrottle.THROTTLE_RATES",
        {
            "login": "1/minute",
            "registration": "1/minute",
            "email_verification_request": "1/minute",
            "password_reset_request": "5/hour",
            "password_reset_confirm": "10/hour",
        },
    )
    @override_settings(
        REST_FRAMEWORK={
            "DEFAULT_AUTHENTICATION_CLASSES": [
                "rest_framework_simplejwt.authentication.JWTAuthentication"
            ],
            "DEFAULT_PERMISSION_CLASSES": [
                "rest_framework.permissions.IsAuthenticated"
            ],
            "DEFAULT_THROTTLE_RATES": {
                "login": "1/minute",
                "registration": "1/minute",
                "email_verification_request": "1/minute",
                "password_reset_request": "5/hour",
                "password_reset_confirm": "10/hour",
            },
        },
        EMAIL_BACKEND="django.core.mail.backends.locmem.EmailBackend",
    )
    def test_login_registration_and_email_verification_are_throttled(self):
        cache.clear()
        login = self.client.post(
            "/api/v1/auth/token/",
            {"email": self.user.email, "password": "StrongPass123!"},
        )
        self.assertEqual(login.status_code, 200)
        self.assertEqual(
            self.client.post(
                "/api/v1/auth/token/",
                {"email": self.user.email, "password": "wrong"},
            ).status_code,
            429,
        )

        payload = {
            "name": "New User",
            "email": "new-user@example.com",
            "password": "NewUserPassword123!",
        }
        self.assertEqual(
            self.client.post("/api/v1/auth/register/", payload).status_code,
            201,
        )
        self.assertEqual(
            self.client.post("/api/v1/auth/register/", payload).status_code,
            429,
        )

        self.client.force_authenticate(user=self.user)
        self.assertEqual(
            self.client.post(
                "/api/v1/auth/email/verification/request/"
            ).status_code,
            200,
        )
        self.assertEqual(
            self.client.post(
                "/api/v1/auth/email/verification/request/"
            ).status_code,
            429,
        )

    def test_user_role_tracks_staff_changes_even_with_update_fields(self):
        self.admin.is_staff = False
        self.admin.is_superuser = False
        self.admin.full_clean()
        self.assertEqual(self.admin.role, User.Role.USER)
        self.admin.save(update_fields=["is_staff", "is_superuser"])
        self.admin.refresh_from_db()
        self.assertEqual(self.admin.role, User.Role.USER)
        self.assertFalse(self.admin.is_staff)
        self.client.force_authenticate(user=self.admin)
        self.assertEqual(
            self.client.get("/api/v1/admin/dashboard/").status_code,
            403,
        )

    def authenticate(self, user):
        response = self.client.post(
            "/api/v1/auth/token/",
            {"email": user.email, "password": "StrongPass123!"},
        )
        self.assertEqual(response.status_code, 200)
        self.client.credentials(
            HTTP_AUTHORIZATION=f"Bearer {response.data['access']}"
        )

    def test_registration_never_assigns_admin_role(self):
        response = self.client.post(
            "/api/v1/auth/register/",
            {
                "name": "New User",
                "email": "new@example.com",
                "password": "SafePassword123!",
                "role": "admin",
            },
        )
        self.assertEqual(response.status_code, 201)
        created = User.objects.get(email="new@example.com")
        self.assertEqual(created.role, User.Role.USER)
        self.assertNotIn("password", response.data)

    def test_user_can_only_read_and_write_own_meals(self):
        self.authenticate(self.user)
        created = self.client.post(
            "/api/v1/meals/",
            {
                "name": "Oatmeal",
                "category": "Breakfast",
                "calories": 150,
                "protein": 5,
                "carbs": 27,
                "fat": 3,
                "notes": "private note",
            },
        )
        self.assertEqual(created.status_code, 201)
        self.assertEqual(self.client.get("/api/v1/meals/").data[0]["name"], "Oatmeal")
        updated = self.client.patch(
            f"/api/v1/meals/{created.data['id']}/",
            {"name": "Overnight oats"},
            format="json",
        )
        self.assertEqual(updated.status_code, 200)
        self.assertEqual(updated.data["name"], "Overnight oats")

        other = User.objects.create_user(
            email="other@example.com", name="Other", password="StrongPass123!"
        )
        self.client.force_authenticate(user=other)
        self.assertEqual(self.client.get("/api/v1/meals/").data, [])
        self.assertEqual(
            self.client.patch(
                f"/api/v1/meals/{created.data['id']}/",
                {"name": "Not yours"},
                format="json",
            ).status_code,
            404,
        )

    def test_admin_dashboard_is_for_admins_only(self):
        self.authenticate(self.user)
        self.assertEqual(self.client.get("/api/v1/admin/dashboard/").status_code, 403)
        self.authenticate(self.admin)
        response = self.client.get("/api/v1/admin/dashboard/")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["registered_accounts"], 2)

    def test_food_catalog_is_admin_managed_and_users_see_published_records_only(self):
        self.authenticate(self.user)
        denied = self.client.post(
            "/api/v1/foods/",
            {"name": "Banana", "category": self.category.id},
        )
        self.assertEqual(denied.status_code, 403)

        self.authenticate(self.admin)
        created = self.client.post(
            "/api/v1/foods/",
            {
                "name": "Banana",
                "barcode": "1234567890123",
                "category": self.category.id,
                "serving_size": "100",
                "serving_unit": "g",
                "calories": 89,
                "protein": "1.10",
                "carbs": "22.80",
                "fat": "0.30",
                "status": "published",
            },
        )
        self.assertEqual(created.status_code, 201)
        self.authenticate(self.user)
        self.assertEqual(len(self.client.get("/api/v1/foods/").data), 1)
        self.assertEqual(
            len(self.client.get("/api/v1/foods/?barcode=1234567890123").data),
            1,
        )
        self.assertEqual(
            self.client.get("/api/v1/foods/?barcode=0000000000000").data,
            [],
        )

        self.authenticate(self.admin)
        invalid_food = self.client.post(
            "/api/v1/foods/",
            {
                "name": "Invalid food",
                "category": self.category.id,
                "serving_size": "0",
                "serving_unit": "g",
                "calories": 100,
                "protein": "-1",
                "carbs": "10",
                "fat": "2",
                "status": "published",
            },
            format="json",
        )
        self.assertEqual(invalid_food.status_code, 400)

    def test_food_database_constraints_reject_invalid_admin_style_writes(self):
        with self.assertRaises(IntegrityError):
            with transaction.atomic():
                Food.objects.create(
                    name="Invalid serving",
                    category=self.category,
                    serving_size=0,
                    serving_unit="g",
                )
        with self.assertRaises(IntegrityError):
            with transaction.atomic():
                Food.objects.create(
                    name="Invalid macro",
                    category=self.category,
                    protein=-1,
                    serving_unit="g",
                )

    def test_food_meal_nutrients_are_calculated_from_published_catalog(self):
        self.authenticate(self.admin)
        food = self.client.post(
            "/api/v1/foods/",
            {
                "name": "Banana",
                "category": self.category.id,
                "serving_size": "100",
                "serving_unit": "g",
                "calories": 89,
                "protein": "1.10",
                "carbs": "22.80",
                "fat": "0.30",
                "status": "published",
            },
            format="json",
        )
        self.assertEqual(food.status_code, 201)

        self.authenticate(self.user)
        logged = self.client.post(
            "/api/v1/meals/",
            {
                "food": food.data["id"],
                "servings": "1.50",
                "name": "Forged name",
                "category": "Breakfast",
                "calories": 9999,
                "protein": 999,
                "carbs": 999,
                "fat": 999,
            },
            format="json",
        )
        self.assertEqual(logged.status_code, 201)
        self.assertEqual(logged.data["name"], "Banana")
        self.assertEqual(logged.data["calories"], 134)
        self.assertEqual(logged.data["protein"], 2)
        self.assertEqual(logged.data["carbs"], 34)
        self.assertEqual(logged.data["fat"], 0)
        self.assertEqual(logged.data["servings"], "1.50")

        updated = self.client.patch(
            f"/api/v1/meals/{logged.data['id']}/",
            {"calories": 1, "protein": 1},
            format="json",
        )
        self.assertEqual(updated.status_code, 200)
        self.assertEqual(updated.data["calories"], 134)
        self.assertEqual(updated.data["protein"], 2)

        invalid_servings = self.client.post(
            "/api/v1/meals/",
            {
                "food": food.data["id"],
                "servings": "0",
                "name": "Banana",
                "category": "Breakfast",
                "calories": 89,
                "protein": 1,
                "carbs": 23,
                "fat": 0,
            },
            format="json",
        )
        self.assertEqual(invalid_servings.status_code, 400)

        self.authenticate(self.admin)
        draft = self.client.post(
            "/api/v1/foods/",
            {
                "name": "Draft food",
                "category": self.category.id,
                "status": "draft",
            },
            format="json",
        )
        self.assertEqual(draft.status_code, 201)
        self.authenticate(self.user)
        unpublished_food = self.client.post(
            "/api/v1/meals/",
            {
                "food": draft.data["id"],
                "servings": "1",
                "name": "Draft food",
                "category": "Breakfast",
                "calories": 10,
                "protein": 1,
                "carbs": 1,
                "fat": 1,
            },
            format="json",
        )
        self.assertEqual(unpublished_food.status_code, 400)

    def test_user_water_is_scoped_and_validated(self):
        self.authenticate(self.user)
        saved = self.client.put("/api/v1/water/today/", {"amount_ml": 750})
        self.assertEqual(saved.status_code, 200)
        self.assertEqual(saved.data["amount_ml"], 750)
        invalid = self.client.put("/api/v1/water/today/", {"amount_ml": 20000})
        self.assertEqual(invalid.status_code, 400)

    def test_admin_can_create_and_deactivate_user_but_user_cannot_manage_accounts(self):
        self.authenticate(self.user)
        denied = self.client.get("/api/v1/admin/users/")
        self.assertEqual(denied.status_code, 403)

        self.authenticate(self.admin)
        created = self.client.post(
            "/api/v1/admin/users/create/",
            {
                "name": "Managed User",
                "email": "managed@example.com",
                "password": "ManagedPassword123!",
            },
        )
        self.assertEqual(created.status_code, 201)
        managed = User.objects.get(email="managed@example.com")
        self.assertEqual(managed.role, User.Role.USER)
        self.assertFalse(managed.is_staff)
        response = self.client.patch(
            f"/api/v1/admin/users/{managed.pk}/",
            {"is_active": False},
            format="json",
        )
        self.assertEqual(response.status_code, 200)
        managed.refresh_from_db()
        self.assertFalse(managed.is_active)
        self.assertNotIn(
            "preferences",
            self.client.get("/api/v1/admin/users/").data[0],
        )

    def test_django_admin_user_add_form_supports_email_username_model(self):
        self.client.force_login(self.admin)
        response = self.client.get("/django-admin/api/user/add/")
        self.assertEqual(response.status_code, 200)

    def test_profile_preferences_and_account_export_are_user_scoped(self):
        self.client.force_authenticate(user=self.user)
        updated = self.client.patch(
            "/api/v1/auth/me/",
            {
                "name": "Updated User",
                "preferences": {
                    "units": "Imperial",
                    "water_reminders": True,
                    "nutrition_goals": {"calories": 2000},
                },
            },
            format="json",
        )
        self.assertEqual(updated.status_code, 200)
        self.assertEqual(updated.data["preferences"]["units"], "Imperial")

        MealRecord.objects.create(
            user=self.user,
            name="Oatmeal",
            category="Breakfast",
            calories=150,
            protein=5,
            carbs=27,
            fat=3,
        )
        export = self.client.get("/api/v1/auth/export/")
        self.assertEqual(export.status_code, 200)
        self.assertEqual(len(export.data["meals"]), 1)

        self.client.force_authenticate(user=self.admin)
        self.assertEqual(self.client.get("/api/v1/auth/export/").data["meals"], [])

    def test_account_password_change_and_deletion_require_current_password(self):
        tokens = self.client.post(
            "/api/v1/auth/token/",
            {"email": self.user.email, "password": "StrongPass123!"},
        ).data
        self.client.credentials(
            HTTP_AUTHORIZATION=f"Bearer {tokens['access']}"
        )
        denied = self.client.post(
            "/api/v1/auth/change-password/",
            {
                "current_password": "wrong-password",
                "new_password": "NewStrongPass456!",
            },
            format="json",
        )
        self.assertEqual(denied.status_code, 400)
        changed = self.client.post(
            "/api/v1/auth/change-password/",
            {
                "current_password": "StrongPass123!",
                "new_password": "NewStrongPass456!",
            },
            format="json",
        )
        self.assertEqual(changed.status_code, 204)
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password("NewStrongPass456!"))
        self.assertEqual(self.client.get("/api/v1/auth/me/").status_code, 401)
        self.client.credentials()
        self.assertEqual(
            self.client.post(
                "/api/v1/auth/token/refresh/",
                {"refresh": tokens["refresh"]},
                format="json",
            ).status_code,
            401,
        )
        self.client.force_authenticate(user=self.user)

        denied_delete = self.client.delete(
            "/api/v1/auth/account/",
            {"password": "wrong-password"},
            format="json",
        )
        self.assertEqual(denied_delete.status_code, 400)
        deleted = self.client.delete(
            "/api/v1/auth/account/",
            {"password": "NewStrongPass456!"},
            format="json",
        )
        self.assertEqual(deleted.status_code, 204)
        self.assertFalse(User.objects.filter(pk=self.user.pk).exists())
        self.assertTrue(
            AuditEvent.objects.filter(action="account.deleted").exists()
        )

    @override_settings(
        EMAIL_BACKEND="django.core.mail.backends.locmem.EmailBackend",
        DEFAULT_FROM_EMAIL="noreply@example.com",
    )
    def test_email_verification_and_password_reset_codes_are_one_time(self):
        self.client.force_authenticate(user=self.user)
        requested = self.client.post("/api/v1/auth/email/verification/request/")
        self.assertEqual(requested.status_code, 200)
        code = re.search(r"\b\d{6}\b", mail.outbox[-1].body).group()
        verified = self.client.post(
            "/api/v1/auth/email/verification/confirm/",
            {"code": code},
            format="json",
        )
        self.assertEqual(verified.status_code, 200)
        self.assertTrue(verified.data["is_email_verified"])
        reused = self.client.post(
            "/api/v1/auth/email/verification/confirm/",
            {"code": code},
            format="json",
        )
        self.assertEqual(reused.status_code, 400)

        reset = self.client.post(
            "/api/v1/auth/password/reset/request/",
            {"email": self.user.email},
            format="json",
        )
        self.assertEqual(reset.status_code, 200)
        reset_code = re.search(r"\b\d{6}\b", mail.outbox[-1].body).group()
        confirmed = self.client.post(
            "/api/v1/auth/password/reset/confirm/",
            {
                "email": self.user.email,
                "code": reset_code,
                "new_password": "ResetStrongPass456!",
            },
            format="json",
        )
        self.assertEqual(confirmed.status_code, 204)
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password("ResetStrongPass456!"))

    @override_settings(
        EMAIL_BACKEND="django.core.mail.backends.locmem.EmailBackend",
        DEFAULT_FROM_EMAIL="noreply@example.com",
    )
    def test_password_reset_code_is_invalidated_after_five_wrong_attempts(self):
        self.client.post(
            "/api/v1/auth/password/reset/request/",
            {"email": self.user.email},
            format="json",
        )
        code = re.search(r"\b\d{6}\b", mail.outbox[-1].body).group()
        for _ in range(5):
            response = self.client.post(
                "/api/v1/auth/password/reset/confirm/",
                {
                    "email": self.user.email,
                    "code": "000000" if code != "000000" else "000001",
                    "new_password": "ResetStrongPass456!",
                },
                format="json",
            )
            self.assertEqual(response.status_code, 400)
        self.assertFalse(self.user.check_password("ResetStrongPass456!"))

    def test_admin_content_announcements_and_audit_are_connected(self):
        self.client.force_authenticate(user=self.admin)
        article = self.client.post(
            "/api/v1/content/",
            {
                "title": "Nutrition basics",
                "summary": "A balanced overview",
                "category": "Nutrition",
                "body": "Eat a variety of foods.",
                "is_published": True,
            },
            format="json",
        )
        self.assertEqual(article.status_code, 201)
        self.client.force_authenticate(user=self.user)
        self.assertEqual(len(self.client.get("/api/v1/content/").data), 1)
        self.assertEqual(
            self.client.post(
                "/api/v1/content/",
                {
                    "title": "Blocked",
                    "summary": "No",
                    "category": "Nutrition",
                    "body": "No",
                    "is_published": True,
                },
                format="json",
            ).status_code,
            403,
        )

        self.client.force_authenticate(user=self.admin)
        announcement = self.client.post(
            "/api/v1/announcements/",
            {"title": "Update", "body": "New catalog items are available."},
            format="json",
        )
        self.assertEqual(announcement.status_code, 201)
        self.client.force_authenticate(user=self.user)
        self.assertEqual(len(self.client.get("/api/v1/announcements/").data), 1)
        self.client.force_authenticate(user=self.admin)
        self.assertGreaterEqual(
            len(self.client.get("/api/v1/admin/audit/").data),
            2,
        )

    def test_admin_report_is_date_filtered_and_aggregate_only(self):
        self.client.force_authenticate(user=self.user)
        MealRecord.objects.create(
            user=self.user,
            name="Private meal",
            category="Lunch",
            calories=300,
            protein=10,
            carbs=30,
            fat=8,
        )
        self.client.force_authenticate(user=self.admin)
        response = self.client.get("/api/v1/admin/reports/")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["meal_records"], 1)
        self.assertNotIn("meals", response.data)
        self.assertEqual(
            self.client.get(
                "/api/v1/admin/reports/?start=not-a-date"
            ).status_code,
            400,
        )

    def test_water_entries_persist_and_keep_daily_total_in_sync(self):
        self.client.force_authenticate(user=self.user)
        created = self.client.post(
            "/api/v1/water/entries/",
            {"amount_ml": 300},
            format="json",
        )
        self.assertEqual(created.status_code, 201)
        self.assertEqual(
            self.client.get("/api/v1/water/today/").data["amount_ml"],
            300,
        )

        updated = self.client.patch(
            f"/api/v1/water/entries/{created.data['id']}/",
            {"amount_ml": 450},
            format="json",
        )
        self.assertEqual(updated.status_code, 200)
        self.assertEqual(
            self.client.get("/api/v1/water/today/").data["amount_ml"],
            450,
        )

        other = User.objects.create_user(
            email="other-water@example.com",
            name="Other",
            password="StrongPass123!",
        )
        self.client.force_authenticate(user=other)
        self.assertEqual(self.client.get("/api/v1/water/entries/").data, [])
        self.assertEqual(
            self.client.delete(
                f"/api/v1/water/entries/{created.data['id']}/"
            ).status_code,
            404,
        )

        self.client.force_authenticate(user=self.user)
        deleted = self.client.delete(
            f"/api/v1/water/entries/{created.data['id']}/"
        )
        self.assertEqual(deleted.status_code, 204)
        self.assertEqual(
            self.client.get("/api/v1/water/today/").data["amount_ml"],
            0,
        )

    def test_daily_water_manual_adjustment_is_preserved_with_itemized_entries(self):
        self.client.force_authenticate(user=self.user)
        created = self.client.post(
            "/api/v1/water/entries/",
            {"amount_ml": 300},
            format="json",
        )
        self.assertEqual(created.status_code, 201)
        updated_total = self.client.put(
            "/api/v1/water/today/",
            {"amount_ml": 750},
            format="json",
        )
        self.assertEqual(updated_total.data["amount_ml"], 750)
        self.assertEqual(updated_total.data["manual_adjustment_ml"], 450)

        updated_entry = self.client.patch(
            f"/api/v1/water/entries/{created.data['id']}/",
            {"amount_ml": 400},
            format="json",
        )
        self.assertEqual(updated_entry.status_code, 200)
        today = self.client.get("/api/v1/water/today/").data
        self.assertEqual(today["amount_ml"], 850)
        self.assertEqual(today["manual_adjustment_ml"], 450)

        self.client.delete(f"/api/v1/water/entries/{created.data['id']}/")
        today = self.client.get("/api/v1/water/today/").data
        self.assertEqual(today["amount_ml"], 450)
        self.assertEqual(today["manual_adjustment_ml"], 450)

    def test_daily_water_endpoint_returns_legacy_historical_total(self):
        target_date = timezone.localdate() - timedelta(days=2)
        DailyWater.objects.create(
            user=self.user,
            date=target_date,
            amount_ml=640,
            manual_adjustment_ml=640,
        )
        self.client.force_authenticate(user=self.user)
        response = self.client.get(
            "/api/v1/water/daily/",
            {"date": target_date.isoformat()},
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["amount_ml"], 640)
        self.assertEqual(response.data["manual_adjustment_ml"], 640)

        recorded_at = timezone.make_aware(
            datetime.combine(target_date, time(hour=12))
        )
        entry = self.client.post(
            "/api/v1/water/entries/",
            {
                "amount_ml": 250,
                "recorded_at": recorded_at.isoformat(),
            },
            format="json",
        )
        self.assertEqual(entry.status_code, 201)
        total = self.client.get(
            "/api/v1/water/daily/",
            {"date": target_date.isoformat()},
        ).data
        self.assertEqual(total["amount_ml"], 890)
        self.assertEqual(total["manual_adjustment_ml"], 640)
        self.assertEqual(
            self.client.get("/api/v1/water/daily/", {"date": "invalid"}).status_code,
            400,
        )

    def test_moving_and_deleting_water_entry_keeps_negative_adjustments_consistent(self):
        today = timezone.localdate()
        recorded_at = timezone.make_aware(
            datetime.combine(today, time(hour=12))
        )
        self.client.force_authenticate(user=self.user)
        entry = self.client.post(
            "/api/v1/water/entries/",
            {"amount_ml": 300, "recorded_at": recorded_at.isoformat()},
            format="json",
        )
        self.assertEqual(entry.status_code, 201)
        adjusted = self.client.put(
            "/api/v1/water/today/",
            {"amount_ml": 100},
            format="json",
        )
        self.assertEqual(adjusted.data["manual_adjustment_ml"], -200)

        yesterday = today - timedelta(days=1)
        moved_at = timezone.make_aware(
            datetime.combine(yesterday, time(hour=12))
        )
        moved = self.client.patch(
            f"/api/v1/water/entries/{entry.data['id']}/",
            {"recorded_at": moved_at.isoformat()},
            format="json",
        )
        self.assertEqual(moved.status_code, 200)
        old_total = self.client.get(
            "/api/v1/water/daily/",
            {"date": today.isoformat()},
        ).data
        new_total = self.client.get(
            "/api/v1/water/daily/",
            {"date": yesterday.isoformat()},
        ).data
        self.assertEqual(old_total["amount_ml"], 0)
        self.assertEqual(old_total["manual_adjustment_ml"], 0)
        self.assertEqual(new_total["amount_ml"], 300)
        self.assertEqual(new_total["manual_adjustment_ml"], 0)

        deleted = self.client.delete(
            f"/api/v1/water/entries/{entry.data['id']}/"
        )
        self.assertEqual(deleted.status_code, 204)
        new_total = self.client.get(
            "/api/v1/water/daily/",
            {"date": yesterday.isoformat()},
        ).data
        self.assertEqual(new_total["amount_ml"], 0)
        self.assertEqual(new_total["manual_adjustment_ml"], 0)

    def test_measurements_are_persisted_and_private_per_account(self):
        self.client.force_authenticate(user=self.user)
        created = self.client.post(
            "/api/v1/measurements/",
            {"weight_kg": "62.50", "height_cm": "168.00"},
            format="json",
        )
        self.assertEqual(created.status_code, 201)
        self.assertEqual(created.data["weight_kg"], "62.50")

        other = User.objects.create_user(
            email="other-measurement@example.com",
            name="Other",
            password="StrongPass123!",
        )
        self.client.force_authenticate(user=other)
        self.assertEqual(self.client.get("/api/v1/measurements/").data, [])
        self.assertEqual(
            self.client.get(
                f"/api/v1/measurements/{created.data['id']}/"
            ).status_code,
            404,
        )

        self.client.force_authenticate(user=self.user)
        invalid = self.client.post(
            "/api/v1/measurements/",
            {"weight_kg": "600"},
            format="json",
        )
        self.assertEqual(invalid.status_code, 400)
