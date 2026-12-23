# planes:home root
defmodule Cadence.Platform.Persistence.SchemaTriggersTest do
  @moduledoc """
  The trigger families still fire after every table moved into its area's schema (DB node,
  DEC-ORCH-25.8, DEC-DB-3). The fifteen trigger functions live in `platform` (shared) and in the
  area of the tables they guard (`models`, `fleet`, `ground_network`, `workspace`); no function is left in
  `public`; a function body that names a table names it with its schema, because no `search_path`
  resolves it.

  Two kinds of check:

    * the catalog: which function serves which table, per area schema, frozen at the counts the squash
      produced, so a trigger lost in a move or a migration shows up here;
    * behaviour: each family runs on a temp probe table that carries the real function, so the
      function body itself (its qualified table names, its messages) is what is exercised. The
      real tables are covered by the feature tests (binding sets, packet definitions, compositions,
      decision records, delivery credentials).

  The test needs every area's schema, so it is pinned to the root.
  """
  use Cadence.DataCase, async: false

  # {function, schema of the function, schema of the table, triggers}
  @expected [
    {"cadence_authored_version_applied", "models", "models", 1},
    {"cadence_decision_record_append_only", "platform", "commanding", 2},
    {"cadence_decision_record_append_only", "platform", "contact_planning", 8},
    {"cadence_decision_record_append_only", "platform", "contacts", 2},
    {"cadence_decision_record_append_only", "platform", "fleet", 20},
    {"cadence_decision_record_append_only", "platform", "models", 2},
    {"cadence_decision_record_append_only", "platform", "platform", 2},
    {"cadence_mission_scope_immutable", "platform", "platform", 1},
    {"cadence_model_revision_withdrawn_terminal", "models", "models", 1},
    {"cadence_provider_delivery_terminal", "ground_network", "ground_network", 6},
    {"cadence_sync_organization_id_from_mission", "platform", "commanding", 5},
    {"cadence_sync_organization_id_from_mission", "platform", "contacts", 3},
    {"cadence_sync_organization_id_from_mission", "platform", "fleet", 14},
    {"cadence_sync_organization_id_from_mission", "platform", "ground_network", 9},
    {"cadence_sync_organization_id_from_mission", "platform", "mission_runtime", 18},
    {"cadence_sync_organization_id_from_mission", "platform", "models", 1},
    {"cadence_sync_organization_id_from_mission", "platform", "platform", 1},
    {"cadence_sync_organization_id_from_mission", "platform", "telemetry", 14},
    {"cadence_sync_organization_id_from_mission", "platform", "workspace", 11},
    {"governed_binding_insert_only", "fleet", "fleet", 2},
    {"governed_binding_set_storage_immutable", "fleet", "fleet", 1},
    {"governed_packet_definition_field_fill_only", "models", "models", 1},
    {"governed_packet_definition_immutable", "models", "models", 2},
    {"governed_packet_definition_no_truncate", "models", "models", 2},
    {"mission_model_composition_immutable", "models", "models", 8}
  ]

  describe "the catalog" do
    test "the fifteen functions are in platform, models, fleet, ground network and workspace, none in public" do
      %{rows: rows} =
        Repo.query!("""
        SELECT n.nspname, count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname NOT IN ('pg_catalog', 'information_schema') GROUP BY n.nspname ORDER BY 1
        """)

      assert rows == [
               ["fleet", 2],
               ["ground_network", 1],
               ["models", 6],
               ["platform", 4],
               ["workspace", 2]
             ]
    end

    test "every trigger is where the squash left it" do
      %{rows: rows} =
        Repo.query!("""
        SELECT p.proname, fn.nspname, tn.nspname, count(*)
        FROM pg_trigger t
        JOIN pg_proc p ON p.oid = t.tgfoid JOIN pg_namespace fn ON fn.oid = p.pronamespace
        JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace tn ON tn.oid = c.relnamespace
        WHERE NOT t.tgisinternal GROUP BY 1, 2, 3 ORDER BY 1, 3
        """)

      expected =
        for {function, function_schema, table_schema, count} <- @expected,
            do: [function, function_schema, table_schema, count]

      assert rows == expected
    end

    test "a platform trigger on a table of every area with a table that has an org id resolves its function" do
      %{rows: rows} =
        Repo.query!("""
        SELECT DISTINCT tn.nspname FROM pg_trigger t
        JOIN pg_proc p ON p.oid = t.tgfoid JOIN pg_class c ON c.oid = t.tgrelid
        JOIN pg_namespace tn ON tn.oid = c.relnamespace
        WHERE p.proname = 'cadence_sync_organization_id_from_mission' ORDER BY 1
        """)

      assert List.flatten(rows) ==
               ~w(commanding contacts fleet ground_network mission_runtime models platform telemetry workspace)
    end
  end

  describe "org-id sync" do
    test "fills the organization from platform.missions when the row names only a mission" do
      mission = "mission-sync-#{System.unique_integer([:positive])}"
      organization = "org-sync-#{System.unique_integer([:positive])}"
      persist_mission_scope(organization, mission)

      probe!("sync_probe", "mission_id text, organization_id text", """
      CREATE TRIGGER sync BEFORE INSERT ON sync_probe
        FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission()
      """)

      Repo.query!("INSERT INTO sync_probe (mission_id) VALUES ($1)", [mission])
      assert %{rows: [[^organization]]} = Repo.query!("SELECT organization_id FROM sync_probe")
    end

    test "leaves a row that names its organization, and a row with no mission, alone" do
      probe!("sync_probe", "mission_id text, organization_id text", """
      CREATE TRIGGER sync BEFORE INSERT ON sync_probe
        FOR EACH ROW EXECUTE FUNCTION platform.cadence_sync_organization_id_from_mission()
      """)

      Repo.query!("INSERT INTO sync_probe VALUES ('m', 'given'), (NULL, NULL)")

      assert %{rows: [["m", "given"], [nil, nil]]} =
               Repo.query!("SELECT mission_id, organization_id FROM sync_probe ORDER BY 1")
    end
  end

  describe "append-only" do
    test "refuses UPDATE, DELETE and TRUNCATE; the test-database purge setting lets a test clean up" do
      probe!("append_probe", "x integer", """
      CREATE TRIGGER append_rows BEFORE UPDATE OR DELETE ON append_probe
        FOR EACH ROW EXECUTE FUNCTION platform.cadence_decision_record_append_only();
      CREATE TRIGGER append_truncate BEFORE TRUNCATE ON append_probe
        FOR EACH STATEMENT EXECUTE FUNCTION platform.cadence_decision_record_append_only();
      """)

      Repo.query!("INSERT INTO append_probe VALUES (1)")

      for sql <- [
            "UPDATE append_probe SET x = 2",
            "DELETE FROM append_probe",
            "TRUNCATE append_probe"
          ] do
        assert_refused(sql, ~r/decision records are append-only: \w+ on append_probe refused/)
      end

      # The purge bypass is honoured only in a test database and only with its setting on.
      assert %{rows: [[false]]} =
               Repo.query!(
                 "SELECT platform.cadence_decision_record_purge_allowed('cadence_test_x')"
               )
    end

    test "a real decision table carries it, in platform, fleet and commanding" do
      for table <-
            ~w(platform.service_identity_accountables fleet.activation_decisions commanding.command_approvals) do
        %{rows: [[count]]} =
          Repo.query!(
            """
            SELECT count(*) FROM pg_trigger t
            WHERE t.tgrelid = $1::text::regclass AND NOT t.tgisinternal
              AND t.tgfoid = 'platform.cadence_decision_record_append_only'::regproc
            """,
            [table]
          )

        assert count == 2, "#{table} lacks its append-only row and truncate triggers"
      end
    end
  end

  describe "immutable" do
    test "a mission's mission_id and organization_id never change (platform.missions)" do
      mission = "mission-immutable-#{System.unique_integer([:positive])}"
      persist_mission_scope("org-immutable-#{System.unique_integer([:positive])}", mission)

      assert_refused(
        "UPDATE platform.missions SET mission_id = 'other' WHERE mission_id = '#{mission}'",
        ~r/never change/
      )

      assert_refused(
        "UPDATE platform.missions SET organization_id = 'other' WHERE mission_id = '#{mission}'",
        ~r/never change/
      )
    end

    test "composition rows, packet definitions and binding sets refuse their changes" do
      probe!("composition_probe", "x integer", """
      CREATE TRIGGER composition BEFORE UPDATE OR DELETE ON composition_probe
        FOR EACH ROW EXECUTE FUNCTION models.mission_model_composition_immutable()
      """)

      probe!("packet_probe", "x integer", """
      CREATE TRIGGER packet_rows BEFORE UPDATE OR DELETE ON packet_probe
        FOR EACH ROW EXECUTE FUNCTION models.governed_packet_definition_immutable();
      CREATE TRIGGER packet_truncate BEFORE TRUNCATE ON packet_probe
        FOR EACH STATEMENT EXECUTE FUNCTION models.governed_packet_definition_no_truncate()
      """)

      probe!(
        "set_probe",
        "storage_form text, content_sha256 text, member_count integer, members_sha256 text",
        """
        CREATE TRIGGER set_storage BEFORE UPDATE ON set_probe
          FOR EACH ROW EXECUTE FUNCTION fleet.governed_binding_set_storage_immutable()
        """
      )

      Repo.query!("INSERT INTO composition_probe VALUES (1)")
      Repo.query!("INSERT INTO packet_probe VALUES (1)")
      Repo.query!("INSERT INTO set_probe VALUES ('rows', 'a', 1, 'b')")

      assert_refused("UPDATE composition_probe SET x = 2", ~r/composition_probe is immutable/)
      assert_refused("DELETE FROM composition_probe", ~r/composition_probe is immutable/)
      assert_refused("UPDATE packet_probe SET x = 2", ~r/packet_probe is immutable under its key/)
      assert_refused("DELETE FROM packet_probe", ~r/packet_probe is immutable under its key/)
      assert_refused("TRUNCATE packet_probe", ~r/TRUNCATE refused/)
      assert_refused("UPDATE set_probe SET member_count = 2", ~r/storage_form.*are immutable/)

      # The columns the trigger does not guard still change.
      assert %{num_rows: 1} = Repo.query!("UPDATE set_probe SET storage_form = storage_form")
    end

    test "a withdrawn model revision stays withdrawn" do
      probe!("revision_probe", "revision_id text, status text", """
      CREATE TRIGGER revision_withdrawn BEFORE UPDATE ON revision_probe
        FOR EACH ROW EXECUTE FUNCTION models.cadence_model_revision_withdrawn_terminal()
      """)

      Repo.query!("INSERT INTO revision_probe VALUES ('r1', 'approved'), ('r2', 'withdrawn')")

      assert %{num_rows: 1} =
               Repo.query!(
                 "UPDATE revision_probe SET status = 'withdrawn' WHERE revision_id = 'r1'"
               )

      assert_refused(
        "UPDATE revision_probe SET status = 'approved' WHERE revision_id = 'r2'",
        ~r/withdrawn is terminal/
      )
    end

    test "a revoked provider delivery credential cannot change" do
      probe!("delivery_probe", "x integer", """
      CREATE TRIGGER delivery BEFORE UPDATE OR DELETE ON delivery_probe
        FOR EACH ROW EXECUTE FUNCTION ground_network.cadence_provider_delivery_terminal()
      """)

      Repo.query!("INSERT INTO delivery_probe VALUES (1)")
      assert_refused("DELETE FROM delivery_probe", ~r/cannot be removed or changed/)
    end

    test "a field is fill-only: NULL to a value once, nothing else" do
      columns =
        "id integer, packet_definition_row_id integer, field_id text, name text, offset_bits integer, " <>
          "size_bits integer, data_type text, byte_order text, engineering_unit text, " <>
          "inserted_at timestamp, parameter_id text, qualified_name text"

      probe!("field_probe", columns, """
      CREATE TRIGGER field_fill BEFORE UPDATE ON field_probe
        FOR EACH ROW EXECUTE FUNCTION models.governed_packet_definition_field_fill_only()
      """)

      Repo.query!("INSERT INTO field_probe (id, name) VALUES (1, 'a')")

      assert %{num_rows: 1} = Repo.query!("UPDATE field_probe SET parameter_id = 'p1'")
      assert_refused("UPDATE field_probe SET parameter_id = 'p2'", ~r/immutable under its key/)
      assert_refused("UPDATE field_probe SET name = 'b'", ~r/immutable under its key/)
    end
  end

  describe "insert-only" do
    test "governed binding artifacts and members refuse UPDATE and DELETE" do
      probe!("binding_probe", "x integer", """
      CREATE TRIGGER binding BEFORE UPDATE OR DELETE ON binding_probe
        FOR EACH ROW EXECUTE FUNCTION fleet.governed_binding_insert_only()
      """)

      Repo.query!("INSERT INTO binding_probe VALUES (1)")
      assert_refused("UPDATE binding_probe SET x = 2", ~r/binding_probe is insert-only/)
      assert_refused("DELETE FROM binding_probe", ~r/binding_probe is insert-only/)
    end

    test "the real binding tables carry the trigger" do
      for table <-
            ~w(fleet.governed_binding_artifacts fleet.governed_binding_set_members) do
        assert %{rows: [[1]]} =
                 Repo.query!(
                   """
                   SELECT count(*) FROM pg_trigger WHERE tgrelid = $1::text::regclass
                     AND tgfoid = 'fleet.governed_binding_insert_only'::regproc
                   """,
                   [table]
                 )
      end
    end
  end

  describe "authored versions" do
    test "an authored version needs its mission's applied monitoring change set (reads management)" do
      columns =
        "change_set_id text, organization_id text, mission_id text, revision_number integer, version integer"

      probe!("authored_probe", columns, """
      CREATE TRIGGER authored AFTER INSERT ON authored_probe
        FOR EACH ROW EXECUTE FUNCTION models.cadence_authored_version_applied()
      """)

      assert_refused(
        "INSERT INTO authored_probe VALUES ('cs', 'org', 'mission', 1, 1)",
        ~r/is not its applied monitoring set's revision/
      )
    end
  end

  # Temp tables are per connection and live as long as the sandbox transaction; each name is used
  # once per test.
  defp probe!(table, columns, triggers) do
    Repo.query!("CREATE TEMP TABLE #{table} (#{columns})")

    triggers
    |> String.split(";\n", trim: true)
    |> Enum.each(&Repo.query!(String.trim(&1)))
  end

  defp assert_refused(sql, message) do
    assert {:error, %Postgrex.Error{postgres: %{message: text}}} =
             Repo.query(sql, [], mode: :savepoint)

    assert text =~ message
  end
end
