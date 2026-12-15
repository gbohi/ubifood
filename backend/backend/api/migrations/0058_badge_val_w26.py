from django.db import migrations, models


def calculer(apps, schema_editor):
    """24 bits de poids faible des badges déjà enregistrés (rapprochement W26 ↔ 10D / 8H)."""
    from api.badges import valeur_w26
    Badge = apps.get_model('api', 'BadgeAcces')
    for b in Badge.objects.all():
        Badge.objects.filter(pk=b.pk).update(val_w26=valeur_w26(b.numero))


class Migration(migrations.Migration):

    dependencies = [
        ('api', '0057_agences_comptoir'),
    ]

    operations = [
        migrations.AddField(
            model_name='badgeacces',
            name='val_w26',
            field=models.CharField(blank=True, db_index=True, max_length=20),
        ),
        migrations.RunPython(calculer, migrations.RunPython.noop),
    ]
