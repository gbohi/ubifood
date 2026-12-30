from django.db import migrations, models


class Migration(migrations.Migration):
    """Import des utilisateurs : mot de passe provisoire à changer à la première connexion."""

    dependencies = [('api', '0061_modes_paiement_actifs')]

    operations = [
        migrations.AddField(model_name='user', name='doit_changer_mdp',
                            field=models.BooleanField(default=False)),
    ]
