from django.db import migrations


def creer(apps, schema_editor):
    apps.get_model('auth', 'Group').objects.get_or_create(name='gestion_badges')


class Migration(migrations.Migration):
    """Rôle « Gestion des badges » : badges d'accès des employés de ses agences, et rien d'autre."""

    dependencies = [
        ('api', '0059_actualites'),
        ('auth', '0012_alter_user_first_name_max_length'),
    ]

    operations = [migrations.RunPython(creer, migrations.RunPython.noop)]
