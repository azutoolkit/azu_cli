require "file_utils"
require "json"
require "./resource"

module AzuCLI
  module Generate
    # The read side of `azu generate scaffold --inertia`: the endpoints that answer with an Inertia page,
    # their typed props, and the page components of the project's client framework. The model, the
    # services, the request contracts and the write endpoints are the web scaffold's: a write redirects
    # with 303, and azu/inertia sends a refused request back to its form with `props.errors`.
    #
    # For `Post` in project `blog`:
    #
    #   src/pages/posts/{record,index,show,new,edit}_props.cr    Blog::Posts::<Action>Props
    #   src/endpoints/posts/{index,show,new,edit}_endpoint.cr    Azu::Inertia.render "Posts/<Action>", props
    #   frontend/pages/Posts/{Index,Show,New,Edit,Form}.<ext>    and fields.js, the list they are drawn from
    class InertiaScaffold
      READS      = %w[index show new edit]
      WRITES     = %w[create update destroy]
      PACKAGES   = {"@inertiajs/react" => "react", "@inertiajs/vue3" => "vue", "@inertiajs/svelte" => "svelte"}
      EXTENSIONS = {"react" => "jsx", "vue" => "vue", "svelte" => "svelte"}

      getter framework : String
      getter namespace : String
      getter singular : String
      getter plural : String
      getter app_module : String
      getter fields : Array(Field)

      # The client framework of the Inertia project in *directory* (react, vue or svelte), or nil when it
      # is not one: the app must load azu/inertia and package.json must name an Inertia adapter.
      def self.framework(directory : String = ".") : String?
        package = File.join(directory, "package.json")
        return unless File.exists?(package) && Dir.exists?(File.join(directory, "frontend/pages"))
        return unless Dir.glob(File.join(directory, "src/*.cr")).any? { |path| File.read(path).includes?(%(require "azu/inertia")) }
        names = JSON.parse(File.read(package)).as_h?.try do |json|
          {"dependencies", "devDependencies"}.flat_map { |key| json[key]?.try(&.as_h?).try(&.keys) || [] of String }
        end
        (names || [] of String).compact_map { |name| PACKAGES[name]? }.first?
      rescue JSON::ParseException
        nil
      end

      def initialize(name : String, attributes : Hash(String, String), @framework : String, @app_module : String = Utils.project_module_name)
        raise ArgumentError.new("Unknown Inertia framework '#{@framework}'") unless EXTENSIONS.has_key?(@framework)
        if message = Resource.name_error(name, @app_module)
          raise ArgumentError.new(message)
        end
        attributes.each_key { |field| Field.name_error(field).try { |problem| raise ArgumentError.new(problem) } }
        @singular = Resource.singular(name)
        @plural = @singular.pluralize
        @namespace = @plural.camelcase
        @fields = Field.columns(attributes)
      end

      def extension : String
        EXTENSIONS[@framework]
      end

      # Why the scaffold cannot be written into *directory*, if it cannot: it never replaces pages.
      def conflict(directory : String = ".") : String?
        existing = files.keys.select { |path| File.exists?(File.join(directory, path)) }
        "#{existing.first} exists: remove it or choose another resource name" unless existing.empty?
      end

      # path => content, relative to the project.
      def files : Hash(String, String)
        files = {"src/pages/#{@plural}/record_props.cr" => record_props}
        READS.each do |action|
          files["src/pages/#{@plural}/#{action}_props.cr"] = props(action)
          files["src/endpoints/#{@plural}/#{action}_endpoint.cr"] = endpoint(action)
        end
        files["frontend/pages/#{@namespace}/fields.js"] = fields_module
        client_pages.each { |name, source| files["frontend/pages/#{@namespace}/#{name}.#{extension}"] = fill(source) }
        files
      end

      def render(directory : String = ".") : Array(String)
        files.map do |path, content|
          target = File.join(directory, path)
          FileUtils.mkdir_p(File.dirname(target))
          File.write(target, content)
          path
        end
      end

      private def model : String
        @singular.camelcase
      end

      private def human_singular : String
        @singular.tr("_", " ")
      end

      private def human_plural : String
        @plural.tr("_", " ")
      end

      private def record_props : String
        requires = %(require "json"\n)
        requires += %(require "uuid/json"\n) if @fields.any? { |field| field.kind == "uuid" }
        <<-CRYSTAL
          #{requires}
          module #{@app_module}
            # One #{human_singular} as the Inertia pages get it: what is listed here is all the browser sees.
            struct #{@namespace}::RecordProps
              include JSON::Serializable

              getter id : Int64?
          #{@fields.map { |field| "    getter #{field.name} : #{field.crystal_type}" }.join("\n")}

              def initialize(record : #{model})
                @id = record.id
          #{@fields.map { |field| "      @#{field.name} = record.#{field.name}" }.join("\n")}
              end
            end
          end

          CRYSTAL
      end

      private def props(action : String) : String
        body = case action
               when "index"
                 <<-CRYSTAL
                       getter records : Array(#{@namespace}::RecordProps)

                       def initialize(records : Array(#{model}))
                         @records = records.map { |record| #{@namespace}::RecordProps.new(record) }
                       end
                   CRYSTAL
               when "new"
                 <<-CRYSTAL
                       def initialize
                       end
                   CRYSTAL
               else
                 <<-CRYSTAL
                       getter record : #{@namespace}::RecordProps

                       def initialize(record : #{model})
                         @record = #{@namespace}::RecordProps.new(record)
                       end
                   CRYSTAL
               end
        <<-CRYSTAL
          require "json"

          module #{@app_module}
            # The props of frontend/pages/#{@namespace}/#{action.camelcase}.#{extension}.
            struct #{@namespace}::#{action.camelcase}Props
              include JSON::Serializable

          #{body}
            end
          end

          CRYSTAL
      end

      private def endpoint(action : String) : String
        name = action.camelcase
        response = "Azu::Inertia::Response(#{@namespace}::#{name}Props)"
        route, call = case action
                      when "index" then {"/#{@plural}", "#{@namespace}::IndexProps.new(#{model}.all.to_a)"}
                      when "new"   then {"/#{@plural}/new", "#{@namespace}::NewProps.new"}
                      when "show"  then {"/#{@plural}/:id", "#{@namespace}::ShowProps.new(record)"}
                      else              {"/#{@plural}/:id/edit", "#{@namespace}::EditProps.new(record)"}
                      end
        find = {"show", "edit"}.includes?(action) ? "      record = #{model}.find?(#{action}_request.id) || raise Azu::Response::NotFound.new(context.request.path)\n" : ""
        <<-CRYSTAL
          module #{@app_module}
            struct #{@namespace}::#{name}Endpoint
              include Azu::Endpoint(#{@namespace}::#{name}Request, #{response})

              get "#{route}"

              # Renders frontend/pages/#{@namespace}/#{name}.#{extension} with these props.
              def call : #{response}
          #{find}      Azu::Inertia.render "#{@namespace}/#{name}", #{call}
              end
            end
          end

          CRYSTAL
      end

      # The control that edits a field in the browser.
      private def input(field : Field) : String
        case field.kind
        when "time", "datetime" then "datetime-local"
        when "date"             then "date"
        when "json"             then "json"
        else                         field.input
        end
      end

      private def step(field : Field) : String?
        "any" if field.input == "number" && !field.crystal_type.starts_with?("Int")
      end

      private def fields_module : String
        list = @fields.map do |field|
          entry = {"name" => field.name, "label" => field.label, "input" => input(field), "required" => !field.nilable? && !field.bool?} of String => String | Bool
          step(field).try { |value| entry["step"] = value }
          "  #{entry.to_json},"
        end
        fill(<<-'JS').sub("%fields%", list.join("\n"))
          // The fields of a %singular%. The form and the pages are drawn from this list, and what the form
          // sends is what %Namespace%::CreateRequest and %Namespace%::UpdateRequest read.
          export const fields = [
          %fields%
          ]

          // What the form starts from: a blank %singular%, or the one being edited.
          export function values(record = {}) {
            return Object.fromEntries(fields.map(field => [field.name, toInput(field, record?.[field.name])]))
          }

          // What the request contract reads: typed JSON, and null for an optional field left empty.
          export function payload(values) {
            return Object.fromEntries(fields.map(field => [field.name, fromInput(field, values[field.name])]))
          }

          // A value as the index and show pages print it.
          export function display(field, value) {
            if (value === null || value === undefined) return ""
            if (field.input === "checkbox") return value ? "Yes" : "No"
            if (field.input === "json") return JSON.stringify(value)
            if (field.input === "date") return String(value).slice(0, 10)
            return String(value)
          }

          function toInput(field, value) {
            if (field.input === "checkbox") return Boolean(value)
            if (value === null || value === undefined) return ""
            if (field.input === "datetime-local") return String(value).slice(0, 16)
            if (field.input === "date") return String(value).slice(0, 10)
            if (field.input === "json") return JSON.stringify(value)
            return String(value)
          }

          function fromInput(field, value) {
            if (field.input === "checkbox") return Boolean(value)
            if (value === "" || value === null || value === undefined) return field.required ? "" : null
            if (field.input === "number") return Number(value)
            if (field.input === "datetime-local") return `${value}:00Z`
            if (field.input === "date") return `${value}T00:00:00Z`
            if (field.input === "json") {
              try {
                return JSON.parse(value)
              } catch {
                return value
              }
            }
            return value
          }

          JS
      end

      private def fill(source : String) : String
        source.gsub("%route%", "/#{@plural}")
          .gsub("%Namespace%", @namespace)
          .gsub("%Title%", human_plural.capitalize)
          .gsub("%singular%", human_singular)
          .gsub("%plural%", human_plural)
      end

      private def client_pages : Hash(String, String)
        case @framework
        when "react" then react_pages
        when "vue"   then vue_pages
        else              svelte_pages
        end
      end

      private def react_pages : Hash(String, String)
        {
          "Index" => <<-'JSX',
            import { Link, router } from "@inertiajs/react"
            import { fields, display } from "./fields"

            export default function Index({ records }) {
              // The request body is JSON, so it names the record as %Namespace%::DestroyRequest reads it.
              const destroy = record => {
                if (confirm("Delete this %singular%?")) router.delete(`%route%/${record.id}`, { data: { id: record.id } })
              }

              return (
                <main className="mx-auto max-w-5xl px-6 py-12">
                  <div className="flex items-center justify-between gap-4">
                    <h1 className="text-3xl font-bold">%Title%</h1>
                    <Link className="btn btn-primary" href="%route%/new">New %singular%</Link>
                  </div>
                  {records.length === 0 ? (
                    <p className="mt-8 text-base-content/70">No %plural% yet.</p>
                  ) : (
                    <div className="mt-8 overflow-x-auto rounded-box border border-base-300 bg-base-100">
                      <table className="table">
                        <thead>
                          <tr>
                            {fields.map(field => <th key={field.name}>{field.label}</th>)}
                            <th></th>
                          </tr>
                        </thead>
                        <tbody>
                          {records.map(record => (
                            <tr key={record.id}>
                              {fields.map(field => <td key={field.name}>{display(field, record[field.name])}</td>)}
                              <td className="space-x-3 text-right">
                                <Link className="link" href={`%route%/${record.id}`}>Show</Link>
                                <Link className="link" href={`%route%/${record.id}/edit`}>Edit</Link>
                                <button className="link link-error" type="button" onClick={() => destroy(record)}>Delete</button>
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  )}
                </main>
              )
            }

            JSX
          "Show" => <<-'JSX',
            import { Link, router } from "@inertiajs/react"
            import { fields, display } from "./fields"

            export default function Show({ record }) {
              const destroy = () => {
                if (confirm("Delete this %singular%?")) router.delete(`%route%/${record.id}`, { data: { id: record.id } })
              }

              return (
                <main className="mx-auto max-w-2xl px-6 py-12">
                  <h1 className="text-3xl font-bold capitalize">%singular%</h1>
                  <dl className="mt-8 space-y-4 rounded-box border border-base-300 bg-base-100 p-6">
                    {fields.map(field => (
                      <div key={field.name}>
                        <dt className="text-sm text-base-content/70">{field.label}</dt>
                        <dd className="whitespace-pre-wrap">{display(field, record[field.name])}</dd>
                      </div>
                    ))}
                  </dl>
                  <div className="mt-6 flex flex-wrap gap-3">
                    <Link className="btn btn-primary" href={`%route%/${record.id}/edit`}>Edit</Link>
                    <button className="btn btn-error btn-outline" type="button" onClick={destroy}>Delete</button>
                    <Link className="btn btn-ghost" href="%route%">Back</Link>
                  </div>
                </main>
              )
            }

            JSX
          "New" => <<-'JSX',
            import Form from "./Form"

            export default function New({ errors }) {
              return (
                <main className="mx-auto max-w-2xl px-6 py-12">
                  <h1 className="text-3xl font-bold">New %singular%</h1>
                  <div className="mt-8 rounded-box border border-base-300 bg-base-100 p-6">
                    <Form errors={errors} action="%route%" method="post" />
                  </div>
                </main>
              )
            }

            JSX
          "Edit" => <<-'JSX',
            import Form from "./Form"

            export default function Edit({ record, errors }) {
              return (
                <main className="mx-auto max-w-2xl px-6 py-12">
                  <h1 className="text-3xl font-bold">Edit %singular%</h1>
                  <div className="mt-8 rounded-box border border-base-300 bg-base-100 p-6">
                    <Form record={record} errors={errors} action={`%route%/${record.id}`} method="patch" />
                  </div>
                </main>
              )
            }

            JSX
          "Form" => <<-'JSX',
            import { useState } from "react"
            import { Link, router } from "@inertiajs/react"
            import { fields, values, payload } from "./fields"

            // The form of the New and Edit pages. A refused request comes back to the same page with `errors`
            // (field => message); what was typed is kept.
            export default function Form({ record, errors = {}, action, method }) {
              const [data, setData] = useState(() => values(record))
              const [busy, setBusy] = useState(false)
              const set = (name, value) => setData(current => ({ ...current, [name]: value }))

              const submit = event => {
                event.preventDefault()
                router.visit(action, {
                  method,
                  data: payload(data),
                  preserveState: "errors",
                  onStart: () => setBusy(true),
                  onFinish: () => setBusy(false),
                })
              }

              return (
                <form className="space-y-6" onSubmit={submit}>
                  {errors.base && <p className="alert alert-error">{errors.base}</p>}
                  {fields.map(field => (
                    <div key={field.name}>
                      {field.input === "checkbox" ? (
                        <label className="flex cursor-pointer items-center gap-3 rounded-box border border-base-300 p-4">
                          <input className="checkbox checkbox-primary" type="checkbox" name={field.name}
                            checked={data[field.name]} onChange={event => set(field.name, event.target.checked)} />
                          <span className="text-sm font-medium">{field.label}</span>
                        </label>
                      ) : (
                        <label className="fieldset block space-y-2">
                          <span className="fieldset-legend p-0">{field.label}</span>
                          {field.input === "textarea" || field.input === "json" ? (
                            <textarea className="textarea w-full" rows="6" name={field.name} required={field.required}
                              value={data[field.name]} onChange={event => set(field.name, event.target.value)} />
                          ) : (
                            <input className="input w-full" type={field.input} step={field.step} name={field.name}
                              required={field.required} value={data[field.name]}
                              onChange={event => set(field.name, event.target.value)} />
                          )}
                        </label>
                      )}
                      {errors[field.name] && <p className="mt-1 text-sm text-error">{errors[field.name]}</p>}
                    </div>
                  ))}
                  <div className="flex flex-wrap gap-3 border-t border-base-300 pt-6">
                    <button className="btn btn-primary" type="submit" disabled={busy}>Save</button>
                    <Link className="btn btn-ghost" href="%route%">Cancel</Link>
                  </div>
                </form>
              )
            }

            JSX
        }
      end

      private def vue_pages : Hash(String, String)
        {
          "Index" => <<-'VUE',
            <script setup>
            import { Link, router } from "@inertiajs/vue3"
            import { fields, display } from "./fields"

            defineProps({ records: { type: Array, required: true } })

            // The request body is JSON, so it names the record as %Namespace%::DestroyRequest reads it.
            function destroy(record) {
              if (confirm("Delete this %singular%?")) router.delete(`%route%/${record.id}`, { data: { id: record.id } })
            }
            </script>

            <template>
              <main class="mx-auto max-w-5xl px-6 py-12">
                <div class="flex items-center justify-between gap-4">
                  <h1 class="text-3xl font-bold">%Title%</h1>
                  <Link class="btn btn-primary" href="%route%/new">New %singular%</Link>
                </div>
                <p v-if="records.length === 0" class="mt-8 text-base-content/70">No %plural% yet.</p>
                <div v-else class="mt-8 overflow-x-auto rounded-box border border-base-300 bg-base-100">
                  <table class="table">
                    <thead>
                      <tr>
                        <th v-for="field in fields" :key="field.name">{{ field.label }}</th>
                        <th></th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr v-for="record in records" :key="record.id">
                        <td v-for="field in fields" :key="field.name">{{ display(field, record[field.name]) }}</td>
                        <td class="space-x-3 text-right">
                          <Link class="link" :href="`%route%/${record.id}`">Show</Link>
                          <Link class="link" :href="`%route%/${record.id}/edit`">Edit</Link>
                          <button class="link link-error" type="button" @click="destroy(record)">Delete</button>
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              </main>
            </template>

            VUE
          "Show" => <<-'VUE',
            <script setup>
            import { Link, router } from "@inertiajs/vue3"
            import { fields, display } from "./fields"

            const props = defineProps({ record: { type: Object, required: true } })

            function destroy() {
              if (confirm("Delete this %singular%?")) router.delete(`%route%/${props.record.id}`, { data: { id: props.record.id } })
            }
            </script>

            <template>
              <main class="mx-auto max-w-2xl px-6 py-12">
                <h1 class="text-3xl font-bold capitalize">%singular%</h1>
                <dl class="mt-8 space-y-4 rounded-box border border-base-300 bg-base-100 p-6">
                  <div v-for="field in fields" :key="field.name">
                    <dt class="text-sm text-base-content/70">{{ field.label }}</dt>
                    <dd class="whitespace-pre-wrap">{{ display(field, record[field.name]) }}</dd>
                  </div>
                </dl>
                <div class="mt-6 flex flex-wrap gap-3">
                  <Link class="btn btn-primary" :href="`%route%/${record.id}/edit`">Edit</Link>
                  <button class="btn btn-error btn-outline" type="button" @click="destroy">Delete</button>
                  <Link class="btn btn-ghost" href="%route%">Back</Link>
                </div>
              </main>
            </template>

            VUE
          "New" => <<-'VUE',
            <script setup>
            import Form from "./Form.vue"

            defineProps({ errors: { type: Object, default: () => ({}) } })
            </script>

            <template>
              <main class="mx-auto max-w-2xl px-6 py-12">
                <h1 class="text-3xl font-bold">New %singular%</h1>
                <div class="mt-8 rounded-box border border-base-300 bg-base-100 p-6">
                  <Form :errors="errors" action="%route%" method="post" />
                </div>
              </main>
            </template>

            VUE
          "Edit" => <<-'VUE',
            <script setup>
            import Form from "./Form.vue"

            defineProps({ record: { type: Object, required: true }, errors: { type: Object, default: () => ({}) } })
            </script>

            <template>
              <main class="mx-auto max-w-2xl px-6 py-12">
                <h1 class="text-3xl font-bold">Edit %singular%</h1>
                <div class="mt-8 rounded-box border border-base-300 bg-base-100 p-6">
                  <Form :record="record" :errors="errors" :action="`%route%/${record.id}`" method="patch" />
                </div>
              </main>
            </template>

            VUE
          "Form" => <<-'VUE',
            <script setup>
            import { reactive, ref } from "vue"
            import { Link, router } from "@inertiajs/vue3"
            import { fields, values, payload } from "./fields"

            // The form of the New and Edit pages. A refused request comes back to the same page with `errors`
            // (field => message); what was typed is kept.
            const props = defineProps({
              record: { type: Object, default: undefined },
              errors: { type: Object, default: () => ({}) },
              action: { type: String, required: true },
              method: { type: String, required: true },
            })

            const data = reactive(values(props.record))
            const busy = ref(false)

            function submit() {
              router.visit(props.action, {
                method: props.method,
                data: payload(data),
                preserveState: "errors",
                onStart: () => (busy.value = true),
                onFinish: () => (busy.value = false),
              })
            }
            </script>

            <template>
              <form class="space-y-6" @submit.prevent="submit">
                <p v-if="errors.base" class="alert alert-error">{{ errors.base }}</p>
                <div v-for="field in fields" :key="field.name">
                  <label v-if="field.input === 'checkbox'" class="flex cursor-pointer items-center gap-3 rounded-box border border-base-300 p-4">
                    <input class="checkbox checkbox-primary" type="checkbox" :name="field.name" v-model="data[field.name]">
                    <span class="text-sm font-medium">{{ field.label }}</span>
                  </label>
                  <label v-else class="fieldset block space-y-2">
                    <span class="fieldset-legend p-0">{{ field.label }}</span>
                    <textarea v-if="field.input === 'textarea' || field.input === 'json'" class="textarea w-full" rows="6"
                      :name="field.name" :required="field.required" v-model="data[field.name]"></textarea>
                    <input v-else class="input w-full" :type="field.input" :step="field.step" :name="field.name"
                      :required="field.required" :value="data[field.name]" @input="data[field.name] = $event.target.value">
                  </label>
                  <p v-if="errors[field.name]" class="mt-1 text-sm text-error">{{ errors[field.name] }}</p>
                </div>
                <div class="flex flex-wrap gap-3 border-t border-base-300 pt-6">
                  <button class="btn btn-primary" type="submit" :disabled="busy">Save</button>
                  <Link class="btn btn-ghost" href="%route%">Cancel</Link>
                </div>
              </form>
            </template>

            VUE
        }
      end

      private def svelte_pages : Hash(String, String)
        {
          "Index" => <<-'SVELTE',
            <script>
              import { Link, router } from "@inertiajs/svelte"
              import { fields, display } from "./fields"

              let { records } = $props()

              // The request body is JSON, so it names the record as %Namespace%::DestroyRequest reads it.
              function destroy(record) {
                if (confirm("Delete this %singular%?")) router.delete(`%route%/${record.id}`, { data: { id: record.id } })
              }
            </script>

            <main class="mx-auto max-w-5xl px-6 py-12">
              <div class="flex items-center justify-between gap-4">
                <h1 class="text-3xl font-bold">%Title%</h1>
                <Link class="btn btn-primary" href="%route%/new">New %singular%</Link>
              </div>
              {#if records.length === 0}
                <p class="mt-8 text-base-content/70">No %plural% yet.</p>
              {:else}
                <div class="mt-8 overflow-x-auto rounded-box border border-base-300 bg-base-100">
                  <table class="table">
                    <thead>
                      <tr>
                        {#each fields as field (field.name)}<th>{field.label}</th>{/each}
                        <th></th>
                      </tr>
                    </thead>
                    <tbody>
                      {#each records as record (record.id)}
                        <tr>
                          {#each fields as field (field.name)}<td>{display(field, record[field.name])}</td>{/each}
                          <td class="space-x-3 text-right">
                            <Link class="link" href={`%route%/${record.id}`}>Show</Link>
                            <Link class="link" href={`%route%/${record.id}/edit`}>Edit</Link>
                            <button class="link link-error" type="button" onclick={() => destroy(record)}>Delete</button>
                          </td>
                        </tr>
                      {/each}
                    </tbody>
                  </table>
                </div>
              {/if}
            </main>

            SVELTE
          "Show" => <<-'SVELTE',
            <script>
              import { Link, router } from "@inertiajs/svelte"
              import { fields, display } from "./fields"

              let { record } = $props()

              function destroy() {
                if (confirm("Delete this %singular%?")) router.delete(`%route%/${record.id}`, { data: { id: record.id } })
              }
            </script>

            <main class="mx-auto max-w-2xl px-6 py-12">
              <h1 class="text-3xl font-bold capitalize">%singular%</h1>
              <dl class="mt-8 space-y-4 rounded-box border border-base-300 bg-base-100 p-6">
                {#each fields as field (field.name)}
                  <div>
                    <dt class="text-sm text-base-content/70">{field.label}</dt>
                    <dd class="whitespace-pre-wrap">{display(field, record[field.name])}</dd>
                  </div>
                {/each}
              </dl>
              <div class="mt-6 flex flex-wrap gap-3">
                <Link class="btn btn-primary" href={`%route%/${record.id}/edit`}>Edit</Link>
                <button class="btn btn-error btn-outline" type="button" onclick={destroy}>Delete</button>
                <Link class="btn btn-ghost" href="%route%">Back</Link>
              </div>
            </main>

            SVELTE
          "New" => <<-'SVELTE',
            <script>
              import Form from "./Form.svelte"

              let { errors = {} } = $props()
            </script>

            <main class="mx-auto max-w-2xl px-6 py-12">
              <h1 class="text-3xl font-bold">New %singular%</h1>
              <div class="mt-8 rounded-box border border-base-300 bg-base-100 p-6">
                <Form {errors} action="%route%" method="post" />
              </div>
            </main>

            SVELTE
          "Edit" => <<-'SVELTE',
            <script>
              import Form from "./Form.svelte"

              let { record, errors = {} } = $props()
            </script>

            <main class="mx-auto max-w-2xl px-6 py-12">
              <h1 class="text-3xl font-bold">Edit %singular%</h1>
              <div class="mt-8 rounded-box border border-base-300 bg-base-100 p-6">
                <Form {record} {errors} action={`%route%/${record.id}`} method="patch" />
              </div>
            </main>

            SVELTE
          "Form" => <<-'SVELTE',
            <script>
              import { untrack } from "svelte"
              import { Link, router } from "@inertiajs/svelte"
              import { fields, values, payload } from "./fields"

              // The form of the New and Edit pages. A refused request comes back to the same page with `errors`
              // (field => message); what was typed is kept.
              let { record = undefined, errors = {}, action, method } = $props()

              let data = $state(untrack(() => values(record)))
              let busy = $state(false)

              function submit(event) {
                event.preventDefault()
                router.visit(action, {
                  method,
                  data: payload(data),
                  preserveState: "errors",
                  onStart: () => (busy = true),
                  onFinish: () => (busy = false),
                })
              }
            </script>

            <form class="space-y-6" onsubmit={submit}>
              {#if errors.base}<p class="alert alert-error">{errors.base}</p>{/if}
              {#each fields as field (field.name)}
                <div>
                  {#if field.input === "checkbox"}
                    <label class="flex cursor-pointer items-center gap-3 rounded-box border border-base-300 p-4">
                      <input class="checkbox checkbox-primary" type="checkbox" name={field.name} checked={data[field.name]}
                        onchange={event => (data[field.name] = event.currentTarget.checked)}>
                      <span class="text-sm font-medium">{field.label}</span>
                    </label>
                  {:else}
                    <label class="fieldset block space-y-2">
                      <span class="fieldset-legend p-0">{field.label}</span>
                      {#if field.input === "textarea" || field.input === "json"}
                        <textarea class="textarea w-full" rows="6" name={field.name} required={field.required}
                          value={data[field.name]} oninput={event => (data[field.name] = event.currentTarget.value)}></textarea>
                      {:else}
                        <input class="input w-full" type={field.input} step={field.step} name={field.name}
                          required={field.required} value={data[field.name]}
                          oninput={event => (data[field.name] = event.currentTarget.value)}>
                      {/if}
                    </label>
                  {/if}
                  {#if errors[field.name]}<p class="mt-1 text-sm text-error">{errors[field.name]}</p>{/if}
                </div>
              {/each}
              <div class="flex flex-wrap gap-3 border-t border-base-300 pt-6">
                <button class="btn btn-primary" type="submit" disabled={busy}>Save</button>
                <Link class="btn btn-ghost" href="%route%">Cancel</Link>
              </div>
            </form>

            SVELTE
        }
      end
    end
  end
end
